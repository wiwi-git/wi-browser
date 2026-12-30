import AppKit
import Observation
import WebKit
import WiProtocol

/// 열린 탭의 목록과 순서, 선택. 웹페이지가 알려 오는 일은 `TabEvents`가 받는다.
@MainActor @Observable
final class TabStore {
    private(set) var tabs: [Tab] = []
    private(set) var selected: Tab?
    /// 화면을 나눴을 때 고른 탭의 옆에 보이는 탭.
    private(set) var beside: Tab?
    private(set) var besideIsLeft = false
    /// 왼쪽 화면이 차지하는 비율.
    private(set) var splitRatio = 0.5
    /// 지금 보이는 탭. 왼쪽부터다.
    var panes: [Tab] {
        guard let selected else { return [] }
        guard let beside else { return [selected] }
        return besideIsLeft ? [beside, selected] : [selected, beside]
    }
    private(set) var groups: [TabGroup] = []
    /// 방금 열렸다고 알릴 탭.
    private(set) var justOpened: Tab?
    let downloads: Downloads
    let history: History
    let bookmarks: Bookmarks
    let readAloud: ReadAloud
    let reader: Reader
    let captions: LiveCaptions
    let floatingVideo = FloatingVideo()
    @ObservationIgnored let siteZoom: SiteZoom
    let extensions: Extensions
    let paths: AppPaths
    @ObservationIgnored let certificates = CertificateExceptions()
    @ObservationIgnored let container = PaneContainer()
    @ObservationIgnored var pickFiles = Dialogs.pickFiles
    /// 사용자가 오른쪽 클릭 메뉴에서 번역을 골랐다.
    @ObservationIgnored var translate: (String) -> Void = { _ in }
    @ObservationIgnored private var nextID = 1
    /// 닫은 내 탭과 있던 자리. 앱을 끄면 잊는다.
    private var closed: [(tab: SavedTab, index: Int)] = []
    @ObservationIgnored private var isRestored = false
    @ObservationIgnored private var configurations: [Profile: WKWebViewConfiguration]
    /// 사용자가 AI에게 넘긴 탭. 개인 로그인은 그대로 쓰고, 읽기 스크립트를 넣는다.
    @ObservationIgnored private let givenConfiguration: WKWebViewConfiguration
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
        givenConfiguration = personal.copy() as! WKWebViewConfiguration
        extensions.install(in: personal, .personal)
        extensions.install(in: ai, .ai)
        captions.player = { [weak self] in
            let tabs = self?.tabs ?? []
            return (tabs.lazy.compactMap(\.webView.soundProcess).first, tabs.contains(where: \.isPlayingSound))
        }
        // 확장을 넣은 뒤에 베껴야 넘긴 탭에서도 광고가 막힌다. 스크립트를 담는 곳은 나눠 개인 탭에 섞이지 않게 한다.
        givenConfiguration.webExtensionController = personal.webExtensionController
        givenConfiguration.userContentController = WKUserContentController()
        givenConfiguration.preferences = personal.preferences.copy() as! WKPreferences
        givenConfiguration.preferences.allowFloatingVideo(false)
        givenConfiguration.preferences.inactiveSchedulingPolicy = .none
        // 읽기 스크립트는 AI가 쓰는 탭에만 넣는다. 개인 탭에는 넣지 않는다.
        for configuration in [ai, givenConfiguration] {
            PageBridge { [weak self] in self?.tab(for: $0)?.page }.install(in: configuration)
        }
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
        popup.group = opener.group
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
        closed.removeAll()
    }

    func dismissNotice() { justOpened = nil }

    /// 보이지 않는 탭도 숨기지 않고 선택된 탭 뒤에 둔다. 그래야 WebKit이 멈추지 않고 입력을 받는다.
    private func attach(_ configuration: WKWebViewConfiguration, _ profile: Profile, _ rules: any TabRules, at index: Int? = nil) -> Tab {
        let webView = profile == .ai || !rules.belongsToUser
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
        tabs.insert(tab, at: index ?? tabs.count)
        extensions.didOpen(tab)
        saveSoon()
        return tab
    }

    func select(_ tab: Tab) {
        guard tabs.contains(where: { $0 === tab }) else { return }
        if tab === beside {
            // 옆에 보이던 탭을 고르면 자리는 그대로 두고 고른 쪽만 바뀐다.
            beside = selected
            besideIsLeft.toggle()
        }
        selected = tab
        tab.isUnseen = false
        arrange()
        tab.wake()
        extensions.didSelect(tab)
        saveSoon()
    }

    // MARK: 화면 나누기

    /// 고른 탭의 옆에 `tab`을 함께 보인다. 다른 탭을 고르면 고른 쪽만 바뀌고 옆은 그대로다.
    func split(with tab: Tab, onLeft: Bool = false) {
        guard selected != nil, tab !== selected, tabs.contains(where: { $0 === tab }) else { return }
        beside = tab
        besideIsLeft = onLeft
        tab.isUnseen = false
        arrange()
        tab.wake()
    }
    func unsplit() {
        beside = nil
        arrange()
    }
    func resizeSplit(_ ratio: Double) {
        splitRatio = min(max(ratio, 0.2), 0.8)
        arrange()
    }
    private func arrange() {
        let panes = panes
        container.arrange(
            behind: tabs.filter { tab in !panes.contains { $0 === tab } }.map(\.webView), panes: panes.map(\.webView), ratio: splitRatio
        ) { [weak self] in self?.resizeSplit($0) }
    }

    /// 탭을 닫는다. 마지막 탭이면 빈 탭을 하나 연다.
    func close(_ tab: Tab) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        if tab.profile == .personal, !tab.isBlank, !tab.usesExtensionConfiguration, tab.rules.belongsToUser {
            closed.append((tab.saved, index))
            if closed.count > 25 { closed.removeFirst() }
        }
        detach(tab)
        dropEmptyGroups()
        if beside === tab { unsplit() }
        if selected === tab {
            // 나눠 보던 한쪽을 닫으면 남은 쪽을 크게 본다.
            if let beside {
                self.beside = nil
                select(beside)
            } else {
                selectNeighbor(of: tab)
            }
        }
        saveSoon()
    }

    /// 개인 탭의 주인을 바꾼다. nil이면 사용자다. 웹뷰의 설정은 바꿀 수 없어, 같은 자리에 새로 만들고 페이지와 뒤로 가기 기록을 옮긴다.
    @discardableResult
    func reopen(_ tab: Tab, rules: (any TabRules)?) -> Tab {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return tab }
        let saved = tab.saved, isSelected = selected === tab
        let new = attach(rules == nil ? configurations[tab.profile]! : givenConfiguration, tab.profile, rules ?? userRules, at: index)
        detach(tab)
        new.restore(saved)
        new.group = tab.group
        if beside === tab { beside = new }
        if isSelected { select(new) } else {
            arrange()
            new.wake()
        }
        return new
    }

    private func detach(_ tab: Tab) {
        tabs.removeAll { $0 === tab }
        if justOpened === tab { justOpened = nil }
        extensions.didClose(tab)
        readAloud.stop(for: tab.webView)
        floatingVideo.didClose(tab)
        tab.webView.stopLoading()
        tab.webView.navigationDelegate = nil
        tab.webView.uiDelegate = nil
        tab.webView.removeFromSuperview()
        tab.rules.didClose(tab)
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

    // MARK: 정리

    var canReopen: Bool { !closed.isEmpty }
    /// 마지막에 닫은 탭을 있던 자리에 되살린다.
    func reopenClosed() {
        guard let last = closed.popLast() else { return }
        let tab = attach(configurations[last.tab.profile]!, last.tab.profile, userRules, at: min(last.index, tabs.count))
        tab.restore(last.tab)
        tab.group = groups.first { $0.id == last.tab.group }
        select(tab)
    }

    func pin(_ tab: Tab, _ isPinned: Bool) {
        tab.isPinned = isPinned
        if isPinned { move(tab, to: nil) }
        saveSoon()
    }
    /// nil이면 묶음에서 뺀다.
    func move(_ tab: Tab, to group: TabGroup?) {
        tab.group = group
        if group != nil { tab.isPinned = false }
        dropEmptyGroups()
        saveSoon()
    }
    func group(_ tab: Tab, named name: String) {
        let group = TabGroup(name: name)
        groups.append(group)
        move(tab, to: group)
    }
    func rename(_ group: TabGroup, _ name: String) {
        group.name = name
        saveSoon()
    }
    func collapse(_ group: TabGroup, _ isCollapsed: Bool) {
        group.isCollapsed = isCollapsed
        saveSoon()
    }
    /// 묶음만 없애고 탭은 남긴다.
    func ungroup(_ group: TabGroup) {
        for tab in tabs where tab.group === group { tab.group = nil }
        dropEmptyGroups()
        saveSoon()
    }
    private func dropEmptyGroups() { groups.removeAll { group in !tabs.contains { $0.group === group } } }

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

    /// 사용자의 탭만 저장한다. AI의 탭은 연결이 끝나면 이어서 쓸 주인이 없다. AI에게 넘긴 탭은 다시 켜면 돌아온다.
    func save() {
        saving?.cancel()
        saving = nil
        // 복원하기 전에 저장하면 지난 탭을 잃는다.
        guard isRestored else { return }
        // 확장의 페이지는 주소가 켤 때마다 바뀌어 다시 열 수 없다.
        let mine = tabs.filter { ($0.rules.belongsToUser || $0.profile == .personal) && !$0.usesExtensionConfiguration }
        archive.write(SavedTabs(tabs: mine.map(\.saved), selected: mine.firstIndex { $0 === selected } ?? 0, groups: groups.map(\.saved)))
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
            groups = (saved.groups ?? []).map(TabGroup.init)
            for item in saved.tabs {
                let tab = attach(configurations[item.profile]!, item.profile, userRules)
                tab.restore(item)
                tab.group = groups.first { $0.id == item.group }
            }
            dropEmptyGroups()
            if isFirst, !tabs.isEmpty { select(tabs[min(max(saved.selected, 0), tabs.count - 1)]) }
        }
        if tabs.isEmpty { open(nil, select: true) }
        // 앱을 켤 때 생긴 탭은 알리지 않는다.
        justOpened = nil
    }
}
