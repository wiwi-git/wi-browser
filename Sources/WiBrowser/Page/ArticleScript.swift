import WebKit

/// 본문을 문단으로 나누고, 읽는 문장을 칠한다. 사용자가 읽기를 눌렀을 때만 페이지에 넣는다.
@MainActor
enum ArticleScript {
    struct Article: Decodable {
        let token: String
        let blocks: [String]
        /// 사용자가 글을 골라 두었으면 그 문단.
        let start: Int
        let language: String
        /// 글이 길어 뒤를 잘랐다.
        let isCut: Bool
    }
    /// 페이지의 스크립트와 서로 볼 수 없다. AI의 읽기 스크립트와도 나눈다. 크게 보기와는 함께 쓴다.
    static let world = WKContentWorld.world(name: "wi-article")

    static func article(in webView: WKWebView) async throws -> Article {
        let json = try await webView.callAsyncJavaScript(source, contentWorld: world) as? String
        return try JSONDecoder().decode(Article.self, from: Data((json ?? "").utf8))
    }

    /// 읽는 곳을 칠하고 화면 안으로 옮긴다. 문서나 문단이 없어졌으면 거짓이다.
    static func mark(_ range: NSRange, block: Int, token: String, scrolls: Bool = true, in webView: WKWebView) async -> Bool {
        let result = try? await webView.callAsyncJavaScript(
            "return globalThis.__read?.token === token && __read.mark(block, from, to, scrolls, zoom)",
            arguments: ["token": token, "block": block, "from": range.location, "to": NSMaxRange(range), "scrolls": scrolls, "zoom": webView.pageZoom], contentWorld: world)
        return result as? Bool == true
    }

    static func clear(in webView: WKWebView) {
        webView.callAsyncJavaScript("globalThis.__read?.clear()", arguments: [:], in: nil, in: world) { _ in }
    }

    static let highlight = "::highlight(wi-reading){background-color:#ffe066;color:#111}"

    /// 광고와 메뉴가 아닌 본문의 요소를 고르는 함수와, 그 안에서 뺄 것.
    static let pickRoot = """
    const pickRoot = (doc = document) => {
      const size = e => e?.innerText?.trim().length ?? 0;
      const body = doc.body;
      // 링크와 메뉴를 뺀 긴 글이 요소마다 얼마나 들었는지. 메뉴가 긴 페이지에서 글자 수만 세면 본문을 놓친다.
      const prose = new Map(), amount = e => prose.get(e) ?? 0;
      if (body) {
        const walker = doc.createTreeWalker(body, NodeFilter.SHOW_TEXT);
        for (let node; (node = walker.nextNode());) {
          const length = node.data.trim().length, parent = node.parentElement;
          if (length < 15 || parent.closest('a,button,nav,aside,footer,script,style,noscript,template,textarea,select') || !parent.checkVisibility()) continue;
          for (let e = parent; e; e = e.parentElement) prose.set(e, amount(e) + length);
        }
      }
      const most = (s, measure) => [...doc.querySelectorAll(s)].map(e => [e, measure(e)]).sort((a, b) => b[1] - a[1])[0]?.[0];
      // 글이 거의 없고 제목과 링크뿐인 목록 페이지는 글자 수로 고른다.
      const measure = amount(body) < 300 ? size : amount;
      const main = most('main,[role=main]', measure), article = most('article', measure);
      const a = article ? measure(article) : 0, m = main ? measure(main) : 0;
      let best = !body ? null : a > Math.max(300, m * .5) ? article : m > Math.max(200, measure(body) * .2) ? main : body;
      // 표시가 없는 사이트는 글이 몰려 있는 안쪽으로 들어간다.
      if (best === body && measure === amount) {
        for (let next; (next = [...best.children].find(e => amount(e) > amount(body) * .7)) && !/^(p|ul|ol|table|tbody|tr|blockquote|pre)$/.test(next.localName);) best = next;
      }
      // 네이버 블로그처럼 글을 통째로 프레임에 두는 곳. 다른 사이트의 프레임은 볼 수 없다.
      const inner = [...doc.querySelectorAll('iframe,frame')].filter(f => {
        const box = f.getBoundingClientRect();
        return box.width > innerWidth * .4 && box.height > innerHeight * .4;
      }).map(f => { try { return f.contentDocument && pickRoot(f.contentDocument); } catch { return null; } }).sort((a, b) => size(b) - size(a))[0];
      return size(inner) > size(best) * 2 ? inner : best;
    };
    const skippedIn = (root, ...more) => ['nav,aside,footer,script,style,noscript,template,button,select,textarea,input,svg,iframe,[hidden],[aria-hidden=true],[role=navigation],[role=complementary],[role=contentinfo],[role=button],[role=search]',
      ...more, ...(root === root.ownerDocument.body ? ['header,[role=banner]'] : [])].join();
    """

    private static let source = """
    globalThis.__read?.clear();
    // 크게 보기를 켰으면 그 화면을 읽고 칠한다.
    const reader = globalThis.__reader;
    \(pickRoot)
    const root = reader?.article ?? pickRoot();
    if (!root) return JSON.stringify({ token: '', blocks: [], start: 0, language: '', isCut: false });
    // 본문이 아닌 것과, 소리로 들으면 방해가 되는 것.
    const skipped = skippedIn(root, 'math,sup');
    const inline = new Map(), isInline = e => {
      if (!inline.has(e)) inline.set(e, /^(inline|contents|ruby)/.test(getComputedStyle(e).display));
      return inline.get(e);
    };
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, node => {
      if (node.nodeType === 3) return NodeFilter.FILTER_ACCEPT;
      if (node.localName === 'br') return NodeFilter.FILTER_ACCEPT;
      if (node.matches(skipped)) return NodeFilter.FILTER_REJECT;
      const style = getComputedStyle(node);
      return style.display === 'none' ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_SKIP;
    });
    const blocks = [];
    let last = null;
    for (let node; blocks.length < 100000 && (node = walker.nextNode());) {
      const style = getComputedStyle(node.parentElement);
      if (style.visibility !== 'visible') continue;
      let block = node.parentElement;
      while (block !== root && isInline(block)) block = block.parentElement;
      // 줄바꿈으로만 문단을 나눈 글이 붙어 읽히지 않게 한다.
      if (node.nodeType === 1) { if (block === last?.element) last.text += '\\n'; continue; }
      if (block !== last?.element) blocks.push(last = { element: block, text: '', parts: [] });
      last.parts.push({ node, from: last.text.length });
      // 소스에서 줄만 바꾼 것은 빈칸이다. 자리를 세므로 길이는 그대로 둔다.
      last.text += style.whiteSpace.startsWith('pre') ? node.data : node.data.replace(/\\s/g, ' ');
    }
    const all = blocks.filter(b => /[\\p{L}\\p{N}]/u.test(b.text));
    const doc = root.ownerDocument, view = doc.defaultView;
    const selected = doc.getSelection().getComposedRanges({ shadowRoots: reader ? [reader.shadow] : [] })[0];
    const picked = !selected || selected.collapsed ? -1 : all.findIndex(b => b.parts.some(p => p.node === selected.startContainer));
    // 한 번에 읽을 만큼만 넘긴다. 뒤쪽의 글을 골라 두었으면 거기부터 센다.
    const most = 5000, first = all.length > most ? Math.max(picked, 0) : 0;
    const kept = all.slice(first, first + most);
    const sheet = new view.CSSStyleSheet();
    sheet.replaceSync('\(highlight)');
    const place = (block, at, end) => {
      const part = block.parts.findLast(p => end ? p.from < at : p.from <= at) ?? block.parts[0];
      return [part.node, Math.min(at - part.from, part.node.data.length)];
    };
    const token = crypto.randomUUID?.() ?? String(Math.random());
    // 뒤로 가기로 돌아왔을 때 칠한 것이 남지 않게 한다.
    const leave = () => globalThis.__read?.clear();
    addEventListener('pagehide', leave);
    globalThis.__read = {
      token,
      mark(index, from, to, scrolls, zoom) {
        const block = kept[index];
        if (!block?.parts.every(p => p.node.isConnected && p.node.ownerDocument.defaultView)) return false;
        const range = doc.createRange();
        range.setStart(...place(block, from, false));
        range.setEnd(...place(block, to, true));
        if (!reader && !doc.adoptedStyleSheets.includes(sheet)) doc.adoptedStyleSheets = [...doc.adoptedStyleSheets, sheet];
        view.CSS.highlights?.set('wi-reading', new view.Highlight(range));
        if (!scrolls) return true;
        const box = range.getBoundingClientRect();
        // 프레임 안의 자리를 창의 자리로 바꾼다.
        let top = box.top;
        for (let w = view; w.frameElement; w = w.parent) top += w.frameElement.getBoundingClientRect().top;
        // 아래에 뜬 조작 막대가 가리는 높이. 크게 볼 때는 막대가 둘이다.
        const covered = (reader ? 140 : 80) / zoom;
        if (top < 60 || top + box.height > innerHeight - covered) {
          const behavior = matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth';
          // 화면보다 긴 문단은 가운데로 옮겨도 읽는 문장이 보이지 않는다.
          if (block.element.getBoundingClientRect().height < innerHeight * .6) block.element.scrollIntoView({ block: 'center', behavior });
          else {
            // 프레임이 글만큼 길면 프레임이 아니라 바깥 창이 스크롤된다.
            let scroller = view;
            while (scroller.frameElement && scroller.document.scrollingElement.scrollHeight <= scroller.innerHeight + 1) scroller = scroller.parent;
            (reader?.page ?? scroller).scrollBy({ top: top - innerHeight * .3, behavior });
          }
        }
        return true;
      },
      clear() {
        removeEventListener('pagehide', leave);
        view.CSS.highlights?.delete('wi-reading');
        doc.adoptedStyleSheets = doc.adoptedStyleSheets.filter(s => s !== sheet);
        delete globalThis.__read;
      },
    };
    return JSON.stringify({ token, blocks: kept.map(b => b.text), start: Math.max(picked, 0) - first, language: document.documentElement.lang, isCut: first + most < all.length });
    """
}
