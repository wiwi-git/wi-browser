import AppKit
import Observation
import WebKit
import WiProtocol

/// 열린 탭의 목록과 순서, 선택. 웹페이지가 알려 오는 일은 `TabEvents`가 받는다.
@MainActor @Observable
final class TabStore {
    private(set) var tabs: [Tab] = []
    private(set) var selected: Tab?
    /// 방금 열렸다고 알릴 탭.
    private(set) var justOpened: Tab?
    let downloads: Downloads
    let history: History
    let bookmarks: Bookmarks
    let readAloud: ReadAloud
    let reader: Reader
    let captions: LiveCaptions
    @ObservationIgnored let siteZoom: SiteZoom
    let extensions: Extensions
    let paths: AppPaths
    @ObservationIgnored let certificates = CertificateExceptions()
    @ObservationIgnored let container = NSView()
    @ObservationIgnored var pickFiles = Dialogs.pickFiles
    /// 사용자가 오른쪽 클릭 메뉴에서 번역을 골랐다.
    @ObservationIgnored var translate: (String) -> Void = { _ in }
    @ObservationIgnored private var nextID = 1
    @ObservationIgnored private var isRestored = false
    @ObservationIgnored private var configurations: [Profile: WKWebViewConfiguration]
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private let archive: PrivateFile<SavedTabs>
    @ObservationIgnored private lazy var events = TabEvents(store: self)
    @ObservationIgnored private lazy var userRules = UserTabRules(store: self)

    init(paths: AppPaths = AppPaths()) {
        self.paths = paths
        downloads = Downloads(folder: paths.downloads)
        history = History(paths: paths)
        bookmarks = Bookmarks(paths: paths)
        readAloud = ReadAloud(paths: paths)
        reader = Reader(paths: paths)
        captions = LiveCaptions(paths: paths)
        siteZoom = SiteZoom(paths: paths)
        archive = PrivateFile(path: paths.tabs, paths: paths)
        extensions = Extensions(paths: paths)
        let personal = Profile.personal.configuration(paths), ai = Profile.ai.configuration(paths)
        configurations = [.personal: personal, .ai: ai]
        extensions.install(in: personal, .personal)
        extensions.install(in: ai, .ai)
        captions.player = { [weak self] in
            let tabs = self?.tabs ?? []
            return (tabs.lazy.compactMap(\.webView.soundProcess).first, tabs.contains(where: \.isPlayingSound))
        }
        // 읽기 스크립트는 AI 프로필에만 넣는다. 개인 탭에는 넣지 않는다.
        PageBridge { [weak self] in self?.tab(for: $0)?.page }.install(in: ai)
        extensions.store = self
    }

    func tab(for webView: WKWebView?) -> Tab? { tabs.first { $0.webView === webView } }

    // MARK: 열고 닫기

    /// `rules`를 생략하면 사용자의 탭이다.
    @discardableResult
    func open(_ url: URL?, profile: Profile = .personal, rules: (any TabRules)? = nil, select: Bool) -> Tab {
        let tab = attach(configurations[profile]!, profile, rules ?? userRules)
        if select || selected == nil { self.select(tab) }
        tab.isBlank = url == nil
        if let url { tab.webView.load(URLRequest(url: url)) }
        announce(tab)
        return tab
    }

    /// 확장의 설정 화면. WebKit이 준 설정으로만 열린다.
    func openExtensionPage(_ url: URL, _ configuration: WKWebViewConfiguration, select: Bool) -> Tab {
        let tab = attach(configuration, .personal, userRules)
        tab.usesExtensionConfiguration = true
        if select { self.select(tab) }
        tab.webView.load(URLRequest(url: url))
        announce(tab)
        return tab
    }

    func openPopup(from opener: Tab, _ configuration: WKWebViewConfiguration) -> Tab {
        let popup = attach(configuration, opener.profile, opener.rules.rulesForPopup())
        popup.usesExtensionConfiguration = opener.usesExtensionConfiguration
        opener.rules.didOpen(popup: popup, from: opener)
        announce(popup)
        return popup
    }

    /// AI의 탭은 여럿이 한꺼번에 열리고 AI 활동에 나오므로 알리지 않는다.
    private func announce(_ tab: Tab) {
        guard tab.rules.belongsToUser else { return }
        tab.isUnseen = tab !== selected
        justOpened = tab
    }
    /// 방문 기록과, 간 곳이 드러나는 확대 기록을 함께 지운다.
    func clearHistory() {
        history.removeAll()
        siteZoom.removeAll()
    }

    func dismissNotice() { justOpened = nil }

    /// 보이지 않는 탭도 숨기지 않고 선택된 탭 뒤에 둔다. 그래야 WebKit이 멈추지 않고 입력을 받는다.
    private func attach(_ configuration: WKWebViewConfiguration, _ profile: Profile, _ rules: any TabRules) -> Tab {
        let webView = profile == .ai
            ? PageView(frame: container.bounds, configuration: configuration) : UserMenuWebView(frame: container.bounds, configuration: configuration)
        let tab = Tab(id: nextID, webView: webView, profile: profile, rules: rules) { [weak self, weak webView] in
            self?.recordVisit(webView)
            self?.saveSoon()
            if let self, let tab = self.tab(for: webView) {
                self.extensions.didChange(tab)
                self.reader.follow(tab)
            }
        }
        nextID += 1
        webView.onTranslate = { [weak self] in self?.translate($0) }
        webView.autoresizingMask = [.width, .height]
        webView.navigationDelegate = events
        webView.uiDelegate = events
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        container.addSubview(webView, positioned: .below, relativeTo: container.subviews.first)
        tabs.append(tab)
        extensions.didOpen(tab)
        saveSoon()
        return tab
    }

    func select(_ tab: Tab) {
        guard tabs.contains(where: { $0 === tab }) else { return }
        selected = tab
        tab.isUnseen = false
        container.subviews = tabs.filter { $0 !== tab }.map(\.webView) + [tab.webView]
        tab.wake()
        extensions.didSelect(tab)
        saveSoon()
    }

    /// 탭을 닫는다. 마지막 탭이면 빈 탭을 하나 연다.
    func close(_ tab: Tab) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        tabs.remove(at: index)
        if justOpened === tab { justOpened = nil }
        extensions.didClose(tab)
        readAloud.stop(for: tab.webView)
        tab.webView.stopLoading()
        tab.webView.navigationDelegate = nil
        tab.webView.uiDelegate = nil
        tab.webView.removeFromSuperview()
        tab.rules.didClose(tab)
        if selected === tab { selectNeighbor(of: tab) }
        saveSoon()
    }

    /// AI 탭으로 갑자기 넘어가지 않도록 사용자의 탭을 먼저 고른다.
    private func selectNeighbor(of closed: Tab) {
        selected = nil
        let mine = tabs.filter(\.rules.belongsToUser)
        if let near = mine.last(where: { $0.id < closed.id }) ?? mine.first { select(near) } else { open(nil, select: true) }
    }

    /// 사용자가 위험을 확인하고 막힌 페이지를 연다.
    func openDespiteCertificate(_ tab: Tab) {
        guard tab.rules.usesCertificateExceptions, let entry = tab.blockedCertificate, let url = tab.failedURL else { return }
        certificates.allow(entry)
        tab.clearError()
        tab.webView.load(URLRequest(url: url))
    }

    // MARK: 저장과 복원

    /// 사용자의 탭이 새 주소를 다 열었으면 방문 기록에 남긴다. 문서를 새로 열지 않고 주소만 바꾸는 사이트도 남는다.
    private func recordVisit(_ webView: WKWebView?) {
        guard let webView, !webView.isLoading, let url = webView.url, let tab = tab(for: webView),
            tab.rules.belongsToUser, tab.loadError == nil
        else { return }
        if tab.recordedURL == url { return history.retitle(url, webView.title ?? "") }
        tab.recordedURL = url
        history.record(url, title: webView.title ?? "")
    }

    /// 사용자의 탭만 저장한다. AI의 탭은 연결이 끝나면 이어서 쓸 주인이 없다.
    func save() {
        saving?.cancel()
        saving = nil
        // 복원하기 전에 저장하면 지난 탭을 잃는다.
        guard isRestored else { return }
        // 확장의 페이지는 주소가 켤 때마다 바뀌어 다시 열 수 없다.
        let mine = tabs.filter { $0.rules.belongsToUser && !$0.usesExtensionConfiguration }
        archive.write(SavedTabs(tabs: mine.map(\.saved), selected: mine.firstIndex { $0 === selected } ?? 0))
        history.save()
    }

    private func saveSoon() {
        guard saving == nil else { return }
        saving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self?.save() }
        }
    }

    func restore() {
        isRestored = true
        // 복원하기 전에 사용자가 연 탭이 있으면 보던 것을 그대로 둔다.
        let isFirst = tabs.isEmpty
        if let saved = archive.read() {
            for item in saved.tabs { attach(configurations[item.profile]!, item.profile, userRules).restore(item) }
            if isFirst, !tabs.isEmpty { select(tabs[min(max(saved.selected, 0), tabs.count - 1)]) }
        }
        if tabs.isEmpty { open(nil, select: true) }
        // 앱을 켤 때 생긴 탭은 알리지 않는다.
        justOpened = nil
    }
}
