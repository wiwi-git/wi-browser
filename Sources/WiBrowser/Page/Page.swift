import Observation
import WebKit

/// 웹뷰에 열린 페이지의 읽기 상태. 탭이나 AI를 모른다.
@MainActor @Observable
final class Page {
    @ObservationIgnored let webView: WKWebView
    var loadError: String?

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
