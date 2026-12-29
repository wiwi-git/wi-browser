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
    }
    /// 페이지의 스크립트와 서로 볼 수 없다. AI의 읽기 스크립트와도 나눈다. 크게 보기와는 함께 쓴다.
    static let world = WKContentWorld.world(name: "wi-read-aloud")

    static func article(in webView: WKWebView) async throws -> Article {
        let json = try await webView.callAsyncJavaScript(source, contentWorld: world) as? String
        return try JSONDecoder().decode(Article.self, from: Data((json ?? "").utf8))
    }

    /// 읽는 곳을 칠하고 화면 안으로 옮긴다. 문서나 문단이 없어졌으면 거짓이다.
    static func mark(_ range: NSRange, block: Int, token: String, in webView: WKWebView) async -> Bool {
        let result = try? await webView.callAsyncJavaScript(
            "return globalThis.__read?.token === token && __read.mark(block, from, to)",
            arguments: ["token": token, "block": block, "from": range.location, "to": NSMaxRange(range)], contentWorld: world)
        return result as? Bool == true
    }

    static func clear(in webView: WKWebView) {
        webView.callAsyncJavaScript("globalThis.__read?.clear()", arguments: [:], in: nil, in: world) { _ in }
    }

    static let highlight = "::highlight(wi-reading){background-color:#ffe066;color:#111}"

    /// 광고와 메뉴가 아닌 본문의 요소를 고르는 함수.
    static let pickRoot = """
    const pickRoot = () => {
      const size = e => e.innerText?.trim().length ?? 0;
      const longest = s => [...document.querySelectorAll(s)].sort((a, b) => size(b) - size(a))[0];
      const body = document.body, main = longest('main,[role=main]'), article = longest('article');
      const m = main ? size(main) : 0, a = article ? size(article) : 0;
      return !body ? null : a > Math.max(500, m * .5) ? article : m > Math.max(200, size(body) * .2) ? main : body;
    };
    """

    private static let source = """
    globalThis.__read?.clear();
    // 크게 보기를 켰으면 그 화면을 읽고 칠한다.
    const reader = globalThis.__reader;
    \(pickRoot)
    const root = reader?.article ?? pickRoot();
    if (!root) return JSON.stringify({ token: '', blocks: [], start: 0, language: '' });
    // 본문이 아닌 것과, 소리로 들으면 방해가 되는 것.
    const skipped = 'nav,aside,footer,script,style,noscript,template,button,select,textarea,input,svg,math,iframe,sup,[hidden],[aria-hidden=true],[role=navigation],[role=complementary],[role=contentinfo],[role=button],[role=search]' + (root === document.body ? ',header,[role=banner]' : '');
    const inline = new Map(), isInline = e => {
      if (!inline.has(e)) inline.set(e, /^(inline|contents|ruby)/.test(getComputedStyle(e).display));
      return inline.get(e);
    };
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT, node => {
      if (node.nodeType === 3) return NodeFilter.FILTER_ACCEPT;
      if (node.matches(skipped)) return NodeFilter.FILTER_REJECT;
      const style = getComputedStyle(node);
      return style.display === 'none' ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_SKIP;
    });
    const blocks = [];
    let last = null;
    for (let node; blocks.length < 5000 && (node = walker.nextNode());) {
      if (getComputedStyle(node.parentElement).visibility !== 'visible') continue;
      let block = node.parentElement;
      while (block !== root && isInline(block)) block = block.parentElement;
      if (block !== last?.element) blocks.push(last = { element: block, text: '', parts: [] });
      last.parts.push({ node, from: last.text.length });
      last.text += node.data;
    }
    const kept = blocks.filter(b => /[\\p{L}\\p{N}]/u.test(b.text));
    const selected = getSelection().getComposedRanges({ shadowRoots: reader ? [reader.shadow] : [] })[0];
    const picked = !selected || selected.collapsed ? -1 : kept.findIndex(b => b.parts.some(p => p.node === selected.startContainer));
    const sheet = new CSSStyleSheet();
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
      mark(index, from, to) {
        const block = kept[index];
        if (!block?.parts.every(p => p.node.isConnected)) return false;
        const range = document.createRange();
        range.setStart(...place(block, from, false));
        range.setEnd(...place(block, to, true));
        if (!reader && !document.adoptedStyleSheets.includes(sheet)) document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
        CSS.highlights?.set('wi-reading', new Highlight(range));
        const box = range.getBoundingClientRect();
        if (box.top < 60 || box.bottom > innerHeight - 110) {
          const behavior = matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth';
          // 화면보다 긴 문단은 가운데로 옮겨도 읽는 문장이 보이지 않는다.
          if (block.element.getBoundingClientRect().height < innerHeight * .6) block.element.scrollIntoView({ block: 'center', behavior });
          else (reader?.page ?? window).scrollBy({ top: box.top - innerHeight * .3, behavior });
        }
        return true;
      },
      clear() {
        removeEventListener('pagehide', leave);
        CSS.highlights?.delete('wi-reading');
        document.adoptedStyleSheets = document.adoptedStyleSheets.filter(s => s !== sheet);
        delete globalThis.__read;
      },
    };
    return JSON.stringify({ token, blocks: kept.map(b => b.text), start: Math.max(picked, 0), language: document.documentElement.lang });
    """
}
