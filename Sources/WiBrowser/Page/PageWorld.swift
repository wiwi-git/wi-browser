import WebKit

/// 읽기 스크립트가 도는 격리된 월드. 페이지의 스크립트와 서로 볼 수 없다.
@MainActor
enum PageWorld {
    static let shared = make()

    /// closed shadow root를 읽을 수 있게 만든다. 근거: ADR 0003.
    private static func make() -> WKContentWorld {
        if #available(macOS 27.0, *) {
            let configuration = WKContentWorld.Configuration()
            configuration.allowAccessingClosedShadowRoots = true
            return WKContentWorld(configuration: configuration)
        }
        // macOS 26에는 공식 API가 없다. 비공개 설정이 있으면 쓰고, 없으면 closed shadow root만 못 읽는다.
        if let type = NSClassFromString("_WKContentWorldConfiguration") as? NSObject.Type {
            let configuration = type.init()
            let make = NSSelectorFromString("_worldWithConfiguration:")
            if configuration.responds(to: NSSelectorFromString("setAllowAccessToClosedShadowRoots:")),
                WKContentWorld.responds(to: make)
            {
                configuration.setValue(true, forKey: "allowAccessToClosedShadowRoots")
                if let world = (WKContentWorld.self as AnyObject).perform(make, with: configuration)?
                    .takeUnretainedValue() as? WKContentWorld
                {
                    return world
                }
            }
        }
        return .world(name: "wi-browser")
    }
}

/// 읽기 스크립트를 넣고, 스크립트가 알려 오는 프레임을 페이지에 기록한다.
@MainActor
final class PageBridge: NSObject, WKScriptMessageHandler {
    private let page: (WKWebView?) -> Page?

    init(page: @escaping (WKWebView?) -> Page?) { self.page = page }

    func install(in configuration: WKWebViewConfiguration) {
        let controller = configuration.userContentController
        controller.addUserScript(WKUserScript(
            source: PageScript.source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: PageWorld.shared))
        controller.add(self, contentWorld: PageWorld.shared, name: "wi")
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let token = message.body as? String, let page = page(message.webView) else { return }
        if message.frameInfo.isMainFrame { page.frames.removeAll() }
        page.frames[token] = message.frameInfo
    }
}
