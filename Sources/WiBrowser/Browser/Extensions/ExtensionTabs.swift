import WebKit

/// 확장에게 보여 주는 탭. 같은 탭에는 늘 같은 것을 줘야 한다.
@MainActor
final class ExtensionTab: NSObject, WKWebExtensionTab {
    private weak var tab: Tab?
    private weak var owner: ExtensionWindow?
    /// 확장에 마지막으로 알린 값.
    private var told: (url: URL?, title: String, isLoading: Bool)

    init(_ tab: Tab, _ owner: ExtensionWindow) {
        self.tab = tab
        told = (tab.url, tab.title, tab.isLoading)
        self.owner = owner
    }

    /// 지난번 알린 뒤에 바뀐 것.
    func takeChanges() -> WKWebExtension.TabChangedProperties {
        guard let tab else { return [] }
        var changed: WKWebExtension.TabChangedProperties = []
        if told.url != tab.url { changed.insert(.URL) }
        if told.title != tab.title { changed.insert(.title) }
        if told.isLoading != tab.isLoading { changed.insert(.loading) }
        told = (tab.url, tab.title, tab.isLoading)
        return changed
    }

    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { owner }
    func indexInWindow(for context: WKWebExtensionContext) -> Int { owner?.tabs.firstIndex { $0 === tab } ?? NSNotFound }
    func webView(for context: WKWebExtensionContext) -> WKWebView? { tab?.webView }
    // 복원했지만 아직 열지 않은 탭은 웹뷰에 주소가 없다.
    func url(for context: WKWebExtensionContext) -> URL? { tab?.url }
    func title(for context: WKWebExtensionContext) -> String? { tab?.title }
    func isSelected(for context: WKWebExtensionContext) -> Bool { tab != nil && owner?.store?.selected === tab }
    func activate(for context: WKWebExtensionContext) async throws { if let tab { owner?.store?.select(tab) } }
    func close(for context: WKWebExtensionContext) async throws { if let tab { owner?.store?.close(tab) } }
}

/// 확장에게는 개인 탭과 AI 탭이 서로 다른 창으로 보인다. 다른 쪽의 탭은 알 수 없다.
@MainActor
final class ExtensionWindow: NSObject, WKWebExtensionWindow {
    private let profile: Profile
    weak var store: TabStore?
    private var handles: [Int: ExtensionTab] = [:]

    init(_ profile: Profile) { self.profile = profile }

    var tabs: [Tab] { store?.tabs.filter { $0.profile == profile } ?? [] }

    func handle(_ tab: Tab) -> ExtensionTab {
        if let handle = handles[tab.id] { return handle }
        let handle = ExtensionTab(tab, self)
        handles[tab.id] = handle
        return handle
    }
    func forget(_ tab: Tab) { handles[tab.id] = nil }

    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { tabs.map(handle) }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? {
        store?.selected.flatMap { $0.profile == profile ? handle($0) : nil }
    }
}

extension URL {
    var isExtensionPage: Bool { scheme?.lowercased() == "webkit-extension" }
}
