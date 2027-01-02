import WebKit
import WiProtocol

/// 확장이 도는 자리. 서로의 탭과 설정을 알 수 없다.
enum ExtensionSpace: CaseIterable {
    case personal, ai
    /// 사용자가 AI에게 넘긴 탭. 로그인은 개인 프로필의 것이지만 AI가 읽고 누르므로 광고 차단만 돈다.
    case given

    @MainActor
    func storage(_ paths: AppPaths) -> WKWebExtensionController.Configuration {
        if paths.isTest { return self == .personal ? paths.testStore.map { .init(identifier: $0) } ?? .nonPersistent() : .nonPersistent() }
        let id = switch self {
        case .personal: "0D4B5C52-7A0E-4A39-9C5B-5E1F3C7A9B10"
        case .ai: "8F1E2D3C-4B5A-4968-8776-A5B4C3D2E1F0"
        case .given: "3A7C9E15-62D8-4B0F-A1E4-D95B7F2C8036"
        }
        return .init(identifier: UUID(uuidString: id)!)
    }
}

extension Tab {
    var extensionSpace: ExtensionSpace { profile == .ai ? .ai : rules.belongsToUser ? .personal : .given }
}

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
    func isSelected(for context: WKWebExtensionContext) -> Bool { tab != nil && owner?.data?.front?.selected === tab }
    func activate(for context: WKWebExtensionContext) async throws { if let tab { tab.store?.select(tab) } }
    func close(for context: WKWebExtensionContext) async throws { if let tab { tab.store?.close(tab) } }
}

/// 확장에게는 자리마다 서로 다른 창으로 보인다. 사용자의 창이 여럿이어도 하나로 보이고, 마지막에 쓴 창의 탭이 고른 탭이다. 다른 쪽의 탭은 알 수 없다.
@MainActor
final class ExtensionWindow: NSObject, WKWebExtensionWindow {
    private let space: ExtensionSpace
    weak var data: BrowserData?
    private var handles: [Int: ExtensionTab] = [:]

    init(_ space: ExtensionSpace) { self.space = space }

    var tabs: [Tab] { data?.allTabs.filter { $0.extensionSpace == space } ?? [] }

    func handle(_ tab: Tab) -> ExtensionTab {
        if let handle = handles[tab.id] { return handle }
        let handle = ExtensionTab(tab, self)
        handles[tab.id] = handle
        return handle
    }
    func forget(_ tab: Tab) { handles[tab.id] = nil }

    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { tabs.map(handle) }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? {
        data?.front?.selected.flatMap { $0.extensionSpace == space ? handle($0) : nil }
    }
}

extension URL {
    var isExtensionPage: Bool { scheme?.lowercased() == "webkit-extension" }
}
