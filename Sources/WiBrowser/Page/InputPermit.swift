import WebKit

/// 웹뷰 하나를 조작해도 된다는 허가. 입력 함수는 이것이 있어야 부를 수 있고, 허가받은 웹뷰에만 입력한다.
/// 앱에서 이것을 만드는 곳은 `PolicyGate`뿐이다. 따르는 타입을 더 만들지 않는다(`ArchitectureTests`가 확인).
@MainActor
protocol InputPermit {
    var webView: WKWebView { get }
}
