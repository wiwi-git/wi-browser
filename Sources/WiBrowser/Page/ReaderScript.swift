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
    const body = document.body, root = pickRoot();
    if (!root) return false;
    const skipped = 'nav,aside,footer,script,style,noscript,template,button,select,textarea,input,svg,iframe,video,audio,canvas,object,embed,[hidden],[aria-hidden=true],[role=navigation],[role=complementary],[role=contentinfo],[role=button],[role=search]' + (root === body ? ',header,[role=banner]' : '');
    const kept = new Set('h1 h2 h3 h4 h5 h6 p ul ol li dl dt dd blockquote pre code em strong b i sub sup ruby rt rp br hr table caption thead tbody tfoot tr td th figure figcaption'.split(' '));
    const web = v => { try { const u = new URL(v, document.baseURI); return /^https?:$/.test(u.protocol) ? u : null; } catch { return null; } };
    const plain = u => u.href.split('#')[0];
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
          if (url && plain(url) !== plain(location)) {
            made = document.createElement('a');
            made.href = url.href;
          }
        } else if (kept.has(tag)) {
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
    const host = document.createElement('div'), shadow = host.attachShadow({ mode: 'closed' }), page = document.createElement('div');
    const sheet = new CSSStyleSheet();
    sheet.replaceSync(`
      :host { all: initial !important; display: block !important; position: fixed !important; inset: 0 !important; width: 100% !important; height: 100% !important; z-index: 2147483647 !important; }
      #page { box-sizing: border-box; height: 100%; overflow: auto; overscroll-behavior: contain; padding: 1.5em max(1em, 50% - 17em) 8em; background: var(--back); color: var(--text); font: 500 var(--size)/1.75 -apple-system, 'Apple SD Gothic Neo', sans-serif; word-break: keep-all; overflow-wrap: anywhere; outline: none; }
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
    page.append(article);
    shadow.append(page);
    // 가려진 페이지는 VoiceOver와 찾기, 탭 키에서도 뺀다.
    const wasInert = body.inert, still = new CSSStyleSheet();
    still.replaceSync('html { overflow: hidden !important }');
    // 투명한 그림은 원래 놓였던 바탕에 두어야 보인다.
    const paper = [body, document.documentElement].map(e => getComputedStyle(e).backgroundColor).find(c => !/, 0\\)$/.test(c)) ?? '#fff';
    const close = () => {
      removeEventListener('pagehide', close);
      host.remove();
      document.adoptedStyleSheets = document.adoptedStyleSheets.filter(s => s !== still);
      body.inert = wasInert;
      delete globalThis.__reader;
    };
    const look = (size, back, text, link) => {
      const y = page.scrollTop / Math.max(page.scrollHeight, 1);
      for (const [name, value] of Object.entries({ size: `${size}px`, back, text, link })) page.style.setProperty(`--${name}`, value);
      // 글자 크기를 바꿔도 읽던 자리에 있게 한다.
      page.scrollTop = y * page.scrollHeight;
    };
    globalThis.__reader = { article, page, shadow, look, close };
    // 뒤로 가기로 돌아왔을 때 덮인 채로 나오지 않게 한다.
    addEventListener('pagehide', close);
    look(size, back, text, link);
    page.style.setProperty('--paper', paper);
    host.popover = 'manual';
    document.documentElement.append(host);
    document.adoptedStyleSheets = [...document.adoptedStyleSheets, still];
    body.inert = true;
    host.showPopover();
    page.focus({ preventScroll: true });
    return true;
    """.replacingOccurrences(of: "${highlight}", with: ArticleScript.highlight)
}
