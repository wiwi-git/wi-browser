import WebKit

/// 사용자의 화면을 그림으로 내보낼 때 가릴 곳을 찾는다. 누른 그때만 페이지에서 돈다.
@MainActor
enum SecretScript {
    /// 비밀번호와 카드 칸, 그리고 속을 볼 수 없는 다른 사이트의 프레임. 결제 칸은 흔히 그런 프레임에 있다.
    static func rects(in webView: WKWebView) async throws -> [CGRect] {
        let found = try await webView.callAsyncJavaScript(source, contentWorld: ArticleScript.world) as? [[Double]]
        guard let found else { throw CocoaError(.featureUnsupported) }
        return found.map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) }
    }

    private static let source = #"""
    const found = [];
    const isSecret = e => e.localName === 'input' && (e.type === 'password'
      || /password|one-time-code|cc-/.test(e.autocomplete || '') || /passw|pwd|cvc|cvv|card-?_?num/i.test(e.name + ' ' + e.id));
    const visit = (root, x, y) => {
      for (const e of root.querySelectorAll('*')) {
        if (e.shadowRoot) visit(e.shadowRoot, x, y);
        const isFrame = /^(iframe|frame|object|embed|fencedframe)$/.test(e.localName);
        if (!isFrame && !isSecret(e)) continue;
        const r = e.getBoundingClientRect();
        if (!r.width || !r.height) continue;
        let inside = null;
        if (isFrame) try { inside = e.contentDocument; } catch {}
        if (inside) visit(inside, x + r.left + e.clientLeft, y + r.top + e.clientTop);
        else found.push([x + r.left, y + r.top, r.width, r.height]);
      }
    };
    visit(document, 0, 0);
    return found;
    """#
}
