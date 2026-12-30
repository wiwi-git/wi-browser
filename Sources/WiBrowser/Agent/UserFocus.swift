import AppKit
import WebKit

/// AI가 뒤나 옆의 탭을 조작하는 동안 WebKit이 입력 위치를 그 탭으로 가져간다. 사용자가 쓰던 자리를 기억했다가 돌려준다.
@MainActor
final class UserFocus {
    private weak var responder: NSResponder?
    private var borrowers = 0

    func lend(in window: NSWindow?) {
        // 여러 AI가 겹쳐 조작해도 처음 자리를 기억한다.
        if borrowers == 0 { responder = window?.firstResponder }
        borrowers += 1
    }

    func giveBack(from webView: WKWebView, isWatched: Bool) {
        borrowers -= 1
        if !isWatched, let responder, webView.window?.firstResponder === webView { webView.window?.makeFirstResponder(responder) }
    }

    /// 조작이 끝나기 전에 사용자가 글을 치면 바로 돌려줘, AI의 페이지에 들어가지 않게 한다.
    func reclaim(in window: NSWindow, unless selected: WKWebView?) {
        guard borrowers > 0, let responder, let taken = window.firstResponder as? WKWebView, taken !== selected, taken !== responder else { return }
        window.makeFirstResponder(responder)
    }
}
