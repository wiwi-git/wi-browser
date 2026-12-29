import AppKit
import WebKit
import WiProtocol

@MainActor
final class Tab {
    let id: Int
    let webView: WKWebView
    /// 이 탭을 연 AI 세션. 사용자가 연 탭은 nil이고 AI가 볼 수 없다.
    var owner: Session?
    /// 문서 토큰 → 프레임. 문서가 바뀌면 토큰도 바뀐다.
    var frames: [String: WKFrameInfo] = [:]
    var frameNumbers: [String: Int] = [:]
    var lastSnapshot: Snapshot?
    var loadError: String?

    init(id: Int, webView: WKWebView, owner: Session?) {
        self.id = id
        self.webView = webView
        self.owner = owner
    }

    var label: String {
        let title = webView.title.flatMap { $0.isEmpty ? nil : $0 } ?? webView.url?.host() ?? "새 탭"
        return (owner.map { "AI \($0.id) · " } ?? "") + title.prefix(24)
    }

    func number(forFrame token: String) -> Int {
        if let number = frameNumbers[token] { return number }
        let number = frameNumbers.count + 1
        frameNumbers[token] = number
        return number
    }
}

/// MCP 연결 하나.
@MainActor
final class Session {
    let id: Int
    var currentTab: Tab?
    init(id: Int) { self.id = id }
}

@MainActor
final class TabStore: NSObject {
    static let world = makeWorld()
    private(set) var tabs: [Tab] = []
    private(set) var selected: Tab?
    let container = NSView()
    var onChange: () -> Void = {}
    private var nextID = 1
    private let configuration = WKWebViewConfiguration()

    override init() {
        super.init()
        // AI용 프로필. 사용자의 Safari와 저장소를 나눈다.
        configuration.websiteDataStore = WKWebsiteDataStore(
            forIdentifier: UUID(uuidString: "6E0B5B0C-4C1D-4E0E-9B7C-0A1B2C3D4E5F")!)
        configuration.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
        configuration.preferences.inactiveSchedulingPolicy = .none
        configuration.userContentController.addUserScript(WKUserScript(
            source: PageScript.source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: Self.world))
        configuration.userContentController.add(self, contentWorld: Self.world, name: "wi")
    }

    /// closed shadow root를 읽을 수 있는 격리된 월드.
    private static func makeWorld() -> WKContentWorld {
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

    @discardableResult
    func open(_ url: URL?, owner: Session?, select: Bool) -> Tab {
        let tab = attach(WKWebView(frame: container.bounds, configuration: configuration), owner: owner)
        if select || selected == nil { self.select(tab) }
        if let url { tab.webView.load(URLRequest(url: url)) }
        return tab
    }

    /// 보이지 않는 탭도 숨기지 않고 선택된 탭 뒤에 둔다. 그래야 WebKit이 멈추지 않고 입력을 받는다.
    private func attach(_ webView: WKWebView, owner: Session?) -> Tab {
        let tab = Tab(id: nextID, webView: webView, owner: owner)
        nextID += 1
        webView.frame = container.bounds
        webView.autoresizingMask = [.width, .height]
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        container.addSubview(webView, positioned: .below, relativeTo: container.subviews.first)
        tabs.append(tab)
        onChange()
        return tab
    }

    func select(_ tab: Tab) {
        selected = tab
        container.subviews = tabs.filter { $0 !== tab }.map(\.webView) + [tab.webView]
        onChange()
    }

    func tab(for webView: WKWebView?) -> Tab? { tabs.first { $0.webView === webView } }
}

extension TabStore: WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let token = message.body as? String, let tab = tab(for: message.webView) else { return }
        if message.frameInfo.isMainFrame { tab.frames.removeAll() }
        tab.frames[token] = message.frameInfo
    }
}

extension TabStore: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        tab(for: webView)?.loadError = nil
        onChange()
    }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { onChange() }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { onChange() }
    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error
    ) {
        // -999는 다른 이동이 시작되어 취소된 것이다.
        if (error as NSError).code != NSURLErrorCancelled { tab(for: webView)?.loadError = error.localizedDescription }
        onChange()
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        tab(for: webView)?.loadError = "웹페이지 프로세스가 종료되었습니다."
        onChange()
    }

    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let opener = tab(for: webView)
        let popup = attach(WKWebView(frame: container.bounds, configuration: configuration), owner: opener?.owner)
        if let session = opener?.owner { session.currentTab = popup } else { select(popup) }
        return popup.webView
    }
}
