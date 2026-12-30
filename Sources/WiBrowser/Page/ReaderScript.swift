import WebKit

/// 본문만 옮겨 적은 화면을 페이지 위에 덮는다. 사용자가 켰을 때만 페이지에 넣는다.
@MainActor
enum ReaderScript {
    struct Look {
        /// 화면에 보이는 크기. 페이지의 확대 배율은 빼고 정한다.
        let size: Double
        let back: String
        let text: String
        let link: String
    }

    /// 읽을 본문이 없으면 거짓이다.
    static func open(_ look: Look, in webView: WKWebView) async -> Bool {
        let result = try? await webView.callAsyncJavaScript(source, arguments: arguments(look, webView), contentWorld: ArticleScript.world)
        return result as? Bool == true
    }

    /// 페이지가 거듭 지워 더는 덮지 못하면 부른다. 웹뷰를 붙잡지 않는다.
    static func whenRemoved(from webView: WKWebView, _ removed: @escaping @MainActor () -> Void) {
        webView.callAsyncJavaScript("return await globalThis.__reader?.removed", arguments: [:], in: nil, in: ArticleScript.world) { result in
            if case .success(let value) = result, value as? Bool == true { removed() }
        }
    }

    static func apply(_ look: Look, in webView: WKWebView) {
        webView.callAsyncJavaScript(
            "globalThis.__reader?.look(size, back, text, link)", arguments: arguments(look, webView), in: nil, in: ArticleScript.world) { _ in }
    }

    static func close(in webView: WKWebView) {
        webView.callAsyncJavaScript("globalThis.__reader?.close()", arguments: [:], in: nil, in: ArticleScript.world) { _ in }
    }

    private static func arguments(_ look: Look, _ webView: WKWebView) -> [String: Any] {
        ["size": look.size / webView.pageZoom, "back": look.back, "text": look.text, "link": look.link]
    }

    /// 페이지의 요소를 복제하지 않고 정해 둔 태그와 속성만 새로 만든다. 스크립트와 이벤트가 따라오지 않는다.
    private static let source = """
    globalThis.__reader?.close();
    \(ArticleScript.pickRoot)
    const root = pickRoot();
    if (!root) return false;
    const source = root.ownerDocument;
    const skipped = skippedIn(root, 'video,audio,canvas,object,embed');
    const kept = new Set('h1 h2 h3 h4 h5 h6 p ul ol li dl dt dd blockquote pre code em strong b i sub sup ruby rt rp br hr table caption thead tbody tfoot tr td th figure figcaption'.split(' '));
    const web = v => { try { const u = new URL(v, source.baseURI); return /^https?:$/.test(u.protocol) ? u : null; } catch { return null; } };
    const plain = u => u.href.split('#')[0];
    // 칸이 하나뿐인 표는 자리를 잡으려고 쓴 것이다. 테두리를 그리지 않는다.
    const isLayout = e => {
      const table = /^(table|tbody|thead|tfoot|tr|td)$/.test(e.localName) && e.closest('table');
      return table && !table.caption && [...table.rows].every(r => r.cells.length < 2 && r.cells[0]?.localName !== 'th');
    };
    const build = (from, into) => {
      const visible = getComputedStyle(from).visibility === 'visible';
      for (const child of from.childNodes) {
        if (child.nodeType === 3 && visible) into.append(child.data);
        if (child.nodeType !== 1 || child.matches(skipped)) continue;
        const style = getComputedStyle(child), tag = child.localName;
        if (style.display === 'none') continue;
        if (tag === 'img') {
          // 아이콘과 추적용 그림은 뺀다.
          const src = web(child.currentSrc || child.src), box = child.getBoundingClientRect();
          if (!src || (box.width && box.width < 60) || (child.naturalWidth && child.naturalWidth < 60)) continue;
          const image = document.createElement('img');
          image.src = src.href;
          image.alt = child.alt;
          into.append(image);
          continue;
        }
        let made = null;
        if (tag === 'a') {
          const url = web(child.getAttribute('href') ?? 'x:');
          // 같은 글 안의 자리로 가는 링크는 가려진 페이지만 움직인다.
          if (url && plain(url) !== plain(source.location)) {
            made = document.createElement('a');
            made.href = url.href;
          }
        } else if (isLayout(child)) made = document.createElement('div');
        else if (kept.has(tag)) {
          made = document.createElement(tag);
          for (const name of ['colspan', 'rowspan', 'start']) if (child.hasAttribute(name)) made.setAttribute(name, child.getAttribute(name));
        } else if (!/^(inline|contents|ruby)/.test(style.display)) made = document.createElement('div');
        if (!made) { build(child, into); continue; }
        if (child.lang) made.lang = child.lang;
        build(child, made);
        if (/^[bh]r$/.test(tag) || made.textContent.trim() || made.querySelector('img')) into.append(made);
      }
    };
    const article = document.createElement('article');
    build(root, article);
    if (article.textContent.replace(/\\s+/g, '').length < 100) return false;
    if (!article.querySelector('h1') && document.title) {
      const heading = document.createElement('h1');
      heading.textContent = document.title;
      article.prepend(heading);
    }

    // 페이지의 모양이 섞이지 않게 나눈다. 안쪽의 !important는 페이지의 !important보다 세다.
    // 모달로 띄워 가려진 페이지를 VoiceOver와 찾기, 탭 키에서 빼고, 페이지가 이미 띄운 모달보다 위에 둔다.
    const host = document.createElement('wi-reader'), shadow = host.attachShadow({ mode: 'closed' }), page = document.createElement('dialog');
    const sheet = new CSSStyleSheet();
    sheet.replaceSync(`
      :host { all: initial !important; display: contents !important; }
      #page { box-sizing: border-box; position: fixed; inset: 0; width: 100%; height: 100%; max-width: none; max-height: none; margin: 0; border: 0; overflow: auto; overscroll-behavior: contain; padding: 1.5em max(1em, 50% - 17em) 8em; background: var(--back); color: var(--text); font: 500 var(--size)/1.75 -apple-system, 'Apple SD Gothic Neo', sans-serif; word-break: keep-all; overflow-wrap: anywhere; outline: none; }
      h1, h2, h3, h4, h5, h6 { line-height: 1.35; margin: 1.4em 0 .5em; font-weight: 800; }
      h1 { font-size: 1.5em; margin-top: 0; } h2 { font-size: 1.3em; } h3, h4, h5, h6 { font-size: 1.12em; }
      p, ul, ol, dl, blockquote, pre, table, figure { margin: 0 0 1em; }
      ul, ol { padding-left: 1.4em; } li { margin-bottom: .35em; }
      a { color: var(--link); text-decoration: underline; text-underline-offset: .15em; text-decoration-thickness: .08em; }
      a:focus-visible { outline: .12em solid var(--link); outline-offset: .12em; }
      blockquote { padding-left: .8em; border-left: .2em solid var(--link); margin-left: 0; }
      img { display: block; max-width: 100%; height: auto; margin: .6em 0; background: var(--paper); }
      figcaption, caption { font-size: .85em; }
      pre, code { font-family: ui-monospace, monospace; font-size: .9em; } pre { white-space: pre-wrap; }
      table { display: block; overflow-x: auto; border-collapse: collapse; } td, th { border: 2px solid currentColor; padding: .3em .5em; text-align: left; }
      hr { border: 0; border-top: 3px solid currentColor; }
      ::selection { background: var(--link); color: var(--back); }
      ${highlight}
    `);
    shadow.adoptedStyleSheets = [sheet];
    host.lang = document.documentElement.lang;
    page.id = 'page';
    page.tabIndex = -1;
    page.autofocus = true;
    page.append(article);
    shadow.append(page);
    const still = new CSSStyleSheet();
    still.replaceSync('html { overflow: hidden !important }');
    // 투명한 그림은 원래 놓였던 바탕에 두어야 보인다.
    const paper = [source.body, source.documentElement].map(e => getComputedStyle(e).backgroundColor).find(c => !/, 0\\)$/.test(c)) ?? '#fff';
    const show = () => {
      document.documentElement.append(host);
      page.showModal();
      // 모양을 먼저 정해야 포커스를 받는다.
      page.getBoundingClientRect();
      page.focus({ preventScroll: true });
    };
    // 페이지가 문서를 다시 그리며 지우면 되돌린다. 거듭 지우면 그만두고 앱에 알린다.
    let lives = 5, tell;
    const removed = new Promise(done => tell = done);
    const watcher = new MutationObserver(() => {
      if (host.isConnected) return;
      if (lives-- > 0) return show();
      tell(true);
      close();
    });
    const leave = () => {
      watcher.disconnect();
      removeEventListener('pagehide', leave);
      host.remove();
      document.adoptedStyleSheets = document.adoptedStyleSheets.filter(s => s !== still);
      delete globalThis.__reader;
      tell(false);
    };
    // 모달을 닫으면 WebKit이 보던 자리로 포커스를 돌려준다.
    const close = () => { if (page.open) page.close(); leave(); };
    // Esc로 화면만 닫혀 막대와 어긋나지 않게 한다.
    page.addEventListener('cancel', e => e.preventDefault());
    // 본문을 누르거나 키를 누를 때 페이지의 처리기가 돌지 않게 한다.
    for (const type of ['click', 'dblclick', 'auxclick', 'contextmenu', 'mousedown', 'mouseup', 'pointerdown', 'pointerup', 'touchstart', 'touchend', 'keydown', 'keypress', 'keyup', 'wheel'])
      page.addEventListener(type, e => e.stopPropagation(), { passive: true });
    const look = (size, back, text, link) => {
      const y = page.scrollTop / Math.max(page.scrollHeight, 1);
      for (const [name, value] of Object.entries({ size: `${size}px`, back, text, link })) page.style.setProperty(`--${name}`, value);
      // 글자 크기를 바꿔도 읽던 자리에 있게 한다.
      page.scrollTop = y * page.scrollHeight;
    };
    globalThis.__reader = { article, page, shadow, look, close, removed };
    // 뒤로 가기로 돌아왔을 때 덮인 채로 나오지 않게 한다.
    addEventListener('pagehide', leave);
    look(size, back, text, link);
    page.style.setProperty('--paper', paper);
    document.adoptedStyleSheets = [...document.adoptedStyleSheets, still];
    show();
    watcher.observe(document.documentElement, { childList: true });
    return true;
    """.replacingOccurrences(of: "${highlight}", with: ArticleScript.highlight)
}
