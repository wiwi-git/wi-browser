import Observation
import WebKit

/// 웹뷰에 열린 페이지의 읽기 상태. 탭이나 AI를 모른다.
@MainActor @Observable
final class Page {
    @ObservationIgnored let webView: WKWebView
    var loadError: String?

    /// 사기나 악성코드로 신고된 페이지. 경고는 페이지를 덮을 뿐이고, 그 아래의 문서는 살아 있어 읽고 누를 수 있다.
    var isUnsafe: Bool { unsafeURL != nil }
    private var unsafeURL: URL?

    func markUnsafe() { unsafeURL = webView.url ?? URL(string: "about:blank") }
    /// 경고는 그 페이지가 열리기 전에 온다. 그 뒤에 열린 것이 신고된 주소면 아직 벗어나지 않은 것이다.
    func didChangeDocument() {
        if webView.url != unsafeURL { unsafeURL = nil }
    }

    /// 신고된 페이지에서 나간다. 돌아갈 곳이 없으면 빈 페이지를 연다.
    func leaveUnsafe() {
        let list = webView.backForwardList
        let visited = list.backList + [list.currentItem].compactMap { $0 }
        // 경고가 뜬 동안 `goBack()`은 신고된 페이지를 다시 연다.
        if let safe = visited.last(where: { $0.url != unsafeURL }) { webView.go(to: safe) }
        else { webView.load(URLRequest(url: URL(string: "about:blank")!)) }
    }

    /// 문서 토큰 → 프레임. 문서가 바뀌면 토큰도 바뀐다.
    @ObservationIgnored var frames: [String: WKFrameInfo] = [:]
    @ObservationIgnored private(set) var frameNumbers: [String: Int] = [:]
    @ObservationIgnored var lastSnapshot: Snapshot?
    /// 마지막 화면 그림의 크기. 창 크기가 바뀌면 그림의 좌표를 쓸 수 없다.
    @ObservationIgnored var shotSize: CGSize?

    init(_ webView: WKWebView) { self.webView = webView }

    var host: String { webView.url?.host() ?? "" }
    /// CSS 픽셀 하나가 화면에서 차지하는 크기.
    var scale: CGFloat { webView.pageZoom * webView.magnification }
    /// 보이는 화면의 CSS 픽셀 크기.
    var viewport: CGSize { CGSize(width: webView.bounds.width / scale, height: webView.bounds.height / scale) }

    func number(forFrame token: String) -> Int {
        if let number = frameNumbers[token] { return number }
        let number = frameNumbers.count + 1
        frameNumbers[token] = number
        return number
    }
}
