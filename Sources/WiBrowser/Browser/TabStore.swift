import AppKit
import Observation
import WebKit
import WiProtocol

/// 창 하나에 열린 탭의 목록과 순서, 선택. 창이 여럿이면 창마다 하나씩 있고, 기록과 설정은 함께 쓴다. 웹페이지가 알려 오는 일은 `TabEvents`가 받는다.
@MainActor @Observable
final class TabStore {
    private(set) var tabs: [Tab] = []
    private(set) var selected: Tab?
    private struct Side {
        var tab: Tab
        var isLeft: Bool
    }
    private var side: Side?
    /// 화면을 나눴을 때 고른 탭의 옆에 보이는 탭.
    var beside: Tab? { side?.tab }
    /// 왼쪽 화면이 차지하는 비율.
    private(set) var splitRatio = 0.5
    /// 지금 보이는 탭. 왼쪽부터다.
    var panes: [Tab] {
        guard let selected else { return [] }
        guard let side else { return [selected] }
        return side.isLeft ? [side.tab, selected] : [selected, side.tab]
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
    let floatingVideo: FloatingVideo
    @ObservationIgnored let siteZoom: SiteZoom
    let preferences: Preferences
    /// 켤 때 보일 것이 없어 연 새 탭. 링크를 눌러 켰으면 여기에 연다.
    @ObservationIgnored private(set) weak var firstBlank: Tab?
    let extensions: Extensions
    let paths: AppPaths
    @ObservationIgnored let certificates: CertificateExceptions
    @ObservationIgnored let container = PaneContainer()
    @ObservationIgnored var pickFiles = Dialogs.pickFiles
    /// 사용자가 오른쪽 클릭 메뉴에서 번역을 골랐다.
    @ObservationIgnored var translate: (String) -> Void = { _ in }
    /// 첫 창의 저장소. 자기가 첫 창이면 nil이다. 탭의 번호, 닫은 탭, 저장은 첫 창이 맡는다.
    @ObservationIgnored private weak var main: TabStore?
    private var others: [TabStore] = []
    @ObservationIgnored private weak var frontStore: TabStore?
    private var first: TabStore { main ?? self }
    /// 모든 창의 탭.
    var allTabs: [Tab] { first.tabs + first.others.flatMap(\.tabs) }
    /// 사용자가 마지막으로 쓴 창.
    var front: TabStore { first.frontStore ?? first }
    /// 사용자의 탭이 모두 없어졌다. 없으면 빈 탭을 연다.
    @ObservationIgnored var didEmpty: (() -> Void)?
    /// 이 창을 앞으로 가져온다.
    @ObservationIgnored var comeForward: () -> Void = {}
    @ObservationIgnored private var nextID = 1
    private var closedTabs = ClosedTabs()
    private var closed: ClosedTabs {
        get { first.closedTabs }
        set { first.closedTabs = newValue }
    }
    /// 전체 화면 영상이 끝나면 미룬 배치를 한다.
    @ObservationIgnored private var arrangesLater = false
    @ObservationIgnored private var isRestored = false
    @ObservationIgnored private var configurations: [Profile: WKWebViewConfiguration]
    /// 사용자가 AI에게 넘긴 탭. 개인 로그인은 그대로 쓰고, 읽기 스크립트를 넣는다.
    @ObservationIgnored private let givenConfiguration: WKWebViewConfiguration
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private let archive: PrivateFile<SavedTabs>
    @ObservationIgnored private lazy var events = TabEvents(store: self)
    @ObservationIgnored private lazy var userRules = UserTabRules()

    init(paths: AppPaths = AppPaths()) {
        self.paths = paths
        let preferences = Preferences(paths: paths)
        self.preferences = preferences
        downloads = Downloads(folder: paths.downloads) { preferences.values.downloadFolder }
        history = History(paths: paths)
        bookmarks = Bookmarks(paths: paths)
        readAloud = ReadAloud(paths: paths)
        reader = Reader(paths: paths)
        captions = LiveCaptions(paths: paths)
        floatingVideo = FloatingVideo()
        certificates = CertificateExceptions()
        siteZoom = SiteZoom(paths: paths, preferences: preferences)
        archive = PrivateFile(path: paths.tabs, paths: paths)
        extensions = Extensions(paths: paths)
        let personal = Profile.personal.configuration(paths), ai = Profile.ai.configuration(paths)
        configurations = [.personal: personal, .ai: ai]
        givenConfiguration = personal.copy() as! WKWebViewConfiguration
        extensions.install(in: personal, .personal)
        extensions.install(in: ai, .ai)
        captions.player = { [weak self] in
            let tabs = self?.allTabs ?? []
            return (tabs.lazy.compactMap(\.webView.soundProcess).first, tabs.contains(where: \.isPlayingSound))
        }
        // 넘긴 탭에서는 AI 탭처럼 광고 차단만 돈다. 스크립트를 담는 곳도 나눠 개인 탭에 섞이지 않게 한다.
        extensions.install(in: givenConfiguration, .given)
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

    /// 창을 하나 더 열 때. 로그인, 기록, 설정을 `other`와 함께 쓴다.
    init(beside other: TabStore) {
        let main = other.first
        self.main = main
        paths = main.paths
        preferences = main.preferences
        downloads = main.downloads
        history = main.history
        bookmarks = main.bookmarks
        readAloud = main.readAloud
        reader = main.reader
        captions = main.captions
        floatingVideo = main.floatingVideo
        certificates = main.certificates
        siteZoom = main.siteZoom
        archive = main.archive
        extensions = main.extensions
        configurations = main.configurations
        givenConfiguration = main.givenConfiguration
        pickFiles = main.pickFiles
        main.others.append(self)
    }

    /// 창을 닫았다.
    func leave() { main?.others.removeAll { $0 === self } }

    func becomeFront() {
        guard front !== self else { return }
        first.frontStore = self
        if let selected { extensions.didSelect(selected) }
    }

    /// 어느 창에 있든 그 탭을 보인다. 사용자가 고른 것에만 쓴다.
    func show(_ tab: Tab) {
        tab.store?.select(tab)
        tab.store?.comeForward()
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
    /// 방문 기록이 비어도 확대 기록과 닫은 탭은 있을 수 있다.
    var hasTraces: Bool { !history.visits.isEmpty || !siteZoom.isEmpty || !closed.isEmpty }
    /// 방문 기록과, 간 곳이 드러나는 확대 기록을 함께 지운다.
    func clearHistory() {
        history.removeAll()
        siteZoom.removeAll()
        closed.removeAll()
    }
    /// 사이트가 이 맥에 남긴 쿠키와 저장 공간을 지운다. 로그인도 풀린다.
    func clearSites(_ profile: Profile) async {
        await configurations[profile]?.websiteDataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }
    func setZoom(_ zoom: Double) {
        preferences.set(\.zoom, zoom)
        siteZoom.refresh(allTabs)
        reader.refresh(allTabs)
    }
    /// 한 페이지의 기록을 지운다. 닫은 탭으로도 다시 열리지 않게 한다.
    func forget(_ url: URL) {
        history.remove(url)
        closed.forget(url)
    }

    func dismissNotice() { justOpened = nil }

    /// 보이지 않는 탭도 숨기지 않고 선택된 탭 뒤에 둔다. 그래야 WebKit이 멈추지 않고 입력을 받는다.
    private func attach(_ configuration: WKWebViewConfiguration, _ profile: Profile, _ rules: any TabRules, at index: Int? = nil) -> Tab {
        let webView = profile == .ai || !rules.belongsToUser
            ? PageView(frame: container.bounds, configuration: configuration) : UserMenuWebView(frame: container.bounds, configuration: configuration)
        // 탭은 다른 창으로 옮겨 갈 수 있다. 일이 생긴 때에 든 창에 알린다.
        let tab = Tab(id: first.nextID, webView: webView, profile: profile, rules: rules) { $0.store?.didChange($0) }
        first.nextID += 1
        webView.onTranslate = { [weak tab] in tab?.store?.translate($0) }
        webView.autoresizingMask = [.width, .height]
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        place(tab, at: index ?? tabs.count)
        extensions.didOpen(tab)
        saveSoon()
        return tab
    }

    private func place(_ tab: Tab, at index: Int) {
        tab.store = self
        tab.webView.navigationDelegate = events
        tab.webView.uiDelegate = events
        tab.webView.frame = container.bounds
        container.addSubview(tab.webView, positioned: .below, relativeTo: container.subviews.first)
        tabs.insert(tab, at: index)
    }

    private func didChange(_ tab: Tab) {
        recordVisit(tab)
        saveSoon()
        extensions.didChange(tab)
        reader.follow(tab)
        if arrangesLater { Task { arrange() } }
    }

    // MARK: 다른 창으로 옮기기

    /// 전체 화면 영상은 다른 창에 있어 옮길 수 없다.
    func canMove(_ tab: Tab) -> Bool { tab.store === self && tab.rules.belongsToUser && tab.webView.fullscreenState == .notInFullscreen }

    /// 사용자의 탭을 다른 창으로 옮긴다. 웹뷰를 그대로 옮기므로 페이지가 이어진다. 하나라도 옮길 수 없으면 그대로 두고 false를 준다.
    @discardableResult
    func move(_ moving: [Tab], to other: TabStore) -> Bool {
        guard other !== self, !moving.isEmpty, moving.allSatisfy(canMove) else { return false }
        let order = ordered
        func isMoving(_ tab: Tab) -> Bool { moving.contains { $0 === tab } }
        // 묶음의 일부만 옮기면 묶음은 남는다.
        for tab in moving where tabs.contains(where: { $0.group === tab.group && !isMoving($0) }) { tab.group = nil }
        for tab in moving {
            let index = extensions.index(of: tab)
            tabs.removeAll { $0 === tab }
            if justOpened === tab { justOpened = nil }
            if let group = tab.group {
                if let same = other.groups.first(where: { $0.id == group.id }) { tab.group = same } else { other.groups.append(group) }
            }
            other.place(tab, at: other.tabs.count)
            extensions.didMove(tab, from: index)
        }
        other.arrange()
        settle(order)
        return true
    }

    func select(_ tab: Tab) {
        guard tabs.contains(where: { $0 === tab }) else { return }
        if tab === beside {
            // 옆에 보이던 탭을 고르면 자리는 그대로 두고 고른 쪽만 바뀐다.
            if let selected, let side { self.side = Side(tab: selected, isLeft: !side.isLeft) }
        }
        selected = tab
        moveFocus(to: tab)
        tab.isUnseen = false
        arrange()
        tab.wake()
        // 확장이 보는 고른 탭은 사용자가 쓰는 창의 것이다.
        if front === self { extensions.didSelect(tab) }
        saveSoon()
    }

    /// 다른 탭의 페이지에 커서가 있었으면 고른 탭으로 옮긴다. 그대로 두면 친 글이 보던 탭이 아니라 앞의 탭에 들어간다.
    private func moveFocus(to tab: Tab) {
        guard let window = container.window, let focused = window.firstResponder as? NSView, !focused.isDescendant(of: tab.webView),
            tabs.contains(where: { focused.isDescendant(of: $0.webView) })
        else { return }
        window.makeFirstResponder(tab.webView)
    }

    // MARK: 화면 나누기

    /// 고른 탭의 옆에 `tab`을 함께 보인다. 다른 탭을 고르면 고른 쪽만 바뀌고 옆은 그대로다.
    func split(with tab: Tab, onLeft: Bool = false) {
        guard selected != nil, tab !== selected, tabs.contains(where: { $0 === tab }) else { return }
        side = Side(tab: tab, isLeft: onLeft)
        tab.isUnseen = false
        arrange()
        tab.wake()
    }
    func unsplit() {
        side = nil
        arrange()
    }
    func resizeSplit(_ ratio: Double) {
        splitRatio = min(max(ratio, 0.2), 0.8)
        arrange()
    }
    private func arrange() {
        // 전체 화면인 웹뷰는 다른 창에 있다. 차례를 바꾸면 그 창에서 끌려 나온다.
        arrangesLater = tabs.contains { $0.webView.fullscreenState != .notInFullscreen }
        guard !arrangesLater else { return }
        let panes = panes
        container.arrange(
            behind: tabs.filter { tab in !panes.contains { $0 === tab } }.map(\.webView), panes: panes.map(\.webView), ratio: splitRatio
        ) { [weak self] in self?.resizeSplit($0) }
    }

    /// 탭을 닫는다. 마지막 탭이면 빈 탭을 하나 연다. `remembers`면 사용자의 탭은 다시 열 수 있다.
    func close(_ tab: Tab, remembers: Bool = true) { close([tab], remembers: remembers) }

    /// 여럿을 함께 닫는다. 하나씩 닫으면 곧 닫을 탭을 골라 불러오게 된다.
    func close(_ closing: [Tab], remembers: Bool = true) {
        let order = ordered
        for tab in closing {
            guard let index = tabs.firstIndex(where: { $0 === tab }) else { continue }
            if remembers, tab.rules.isUsersTab, !tab.isBlank, !tab.usesExtensionConfiguration {
                closed.add(.init(tab: tab.saved, group: tab.group?.saved, index: index))
            }
            detach(tab)
        }
        settle(order)
    }

    /// 탭이 빠져나간 뒤에 볼 것을 정한다. `order`는 빠지기 전의 차례다.
    private func settle(_ order: [Tab]) {
        dropEmptyGroups()
        func isOpen(_ tab: Tab) -> Bool { tabs.contains { $0 === tab } }
        if let beside, !isOpen(beside) { side = nil }
        if let selected, !isOpen(selected) {
            // 나눠 보던 한쪽을 닫으면 남은 쪽을 크게 본다.
            if let beside {
                side = nil
                select(beside)
            } else {
                selectNeighbor(of: selected, in: order)
            }
        } else {
            arrange()
        }
        saveSoon()
    }

    /// 사용자의 탭을 AI에게 넘긴다.
    func lend(_ tab: Tab, rules: any TabRules) -> Tab { replace(tab, givenConfiguration, rules) }
    /// 넘긴 탭을 사용자에게 돌려준다.
    @discardableResult
    func returnToUser(_ tab: Tab) -> Tab { replace(tab, configurations[tab.profile]!, userRules) }

    /// 탭의 주인을 바꾼다. 웹뷰의 설정은 바꿀 수 없어, 같은 자리에 새로 만들고 페이지와 뒤로 가기 기록을 옮긴다.
    private func replace(_ tab: Tab, _ configuration: WKWebViewConfiguration, _ rules: any TabRules) -> Tab {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return tab }
        let saved = tab.saved
        let new = attach(configuration, tab.profile, rules, at: index)
        new.restore(saved)
        new.group = tab.group
        new.recordedURL = tab.recordedURL
        if beside === tab { side?.tab = new }
        let isSelected = selected === tab
        if isSelected { selected = new }
        detach(tab)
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
        tab.store = nil
        tab.rules.didClose(tab)
    }

    /// AI 탭으로 갑자기 넘어가지 않도록 사용자의 탭을 먼저 고른다.
    private func selectNeighbor(of closed: Tab, in order: [Tab]) {
        selected = nil
        func isMine(_ tab: Tab) -> Bool { tab.rules.belongsToUser && tabs.contains { $0 === tab } }
        let index = order.firstIndex { $0 === closed } ?? 0
        if let near = order[..<index].last(where: isMine) ?? order[index...].first(where: isMine) ?? tabs.first(where: isMine) {
            select(near)
        } else if let didEmpty {
            didEmpty()
        } else {
            open(nil, select: true)
        }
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
        guard let last = closed.takeLast() else { return }
        let tab = attach(configurations[last.tab.profile]!, last.tab.profile, userRules, at: min(last.index, tabs.count))
        tab.restore(last.tab)
        if let group = last.group, !groups.contains(where: { $0.id == group.id }) { groups.append(TabGroup(group)) }
        tab.group = groups.first { $0.id == last.group?.id }
        select(tab)
    }

    func pin(_ tab: Tab, _ isPinned: Bool) {
        tab.isPinned = isPinned
        dropEmptyGroups()
        saveSoon()
    }
    /// nil이면 묶음에서 뺀다.
    func move(_ tab: Tab, to group: TabGroup?) {
        tab.group = group
        dropEmptyGroups()
        saveSoon()
    }
    /// 같은 줄(고정, 묶음, 나머지) 안에서 `steps`칸 옮긴다. 음수면 왼쪽이다. 끝이라 그대로면 false를 준다.
    @discardableResult
    func move(_ tab: Tab, by steps: Int) -> Bool {
        let row = row(of: tab)
        guard let from = row.firstIndex(where: { $0 === tab }) else { return false }
        let target = row[min(max(from + steps, 0), row.count - 1)]
        guard target !== tab, let old = tabs.firstIndex(where: { $0 === tab }), let new = tabs.firstIndex(where: { $0 === target }) else { return false }
        let index = extensions.index(of: tab)
        // 줄 사이에 낀 다른 줄의 탭은 그대로 두고, 가려는 자리의 탭 바로 앞이나 뒤에 놓는다.
        tabs.insert(tabs.remove(at: old), at: new)
        extensions.didMove(tab, from: index)
        saveSoon()
        return true
    }
    func group(_ tab: Tab, named name: String) {
        let group = TabGroup(name: String(name.prefix(60)))
        groups.append(group)
        move(tab, to: group)
    }
    func rename(_ group: TabGroup, _ name: String) {
        group.name = String(name.prefix(60))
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
    private func recordVisit(_ tab: Tab) {
        let webView = tab.webView
        guard !webView.isLoading, let url = webView.url,
            tab.rules.belongsToUser, tab.loadError == nil
        else { return }
        if tab.recordedURL == url { return history.retitle(url, webView.title ?? "") }
        tab.recordedURL = url
        // 끈 동안 본 페이지가 다시 켠 뒤에 남지 않게, 지나간 것으로 적어 둔다.
        guard preferences.values.keepsHistory else { return }
        history.record(url, title: webView.title ?? "")
    }

    /// 사용자가 보던 탭만 저장한다. AI의 탭은 연결이 끝나면 이어서 쓸 주인이 없다. AI에게 넘긴 탭은 다시 켜면 돌아온다.
    /// 모든 창의 탭을 함께 저장한다. 다시 켜면 한 창에 모인다.
    func save() {
        if let main { return main.save() }
        saving?.cancel()
        saving = nil
        // 복원하기 전에 저장하면 지난 탭을 잃는다.
        guard isRestored else { return }
        // 확장의 페이지는 주소가 켤 때마다 바뀌어 다시 열 수 없다.
        let mine = allTabs.filter { $0.rules.isUsersTab && !$0.usesExtensionConfiguration }
        archive.write(SavedTabs(tabs: mine.map(\.saved), selected: mine.firstIndex { $0 === front.selected } ?? 0, groups: ([self] + others).flatMap(\.groups).map(\.saved)))
        history.save()
    }

    private func saveSoon() {
        if let main { return main.saveSoon() }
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
            // 그사이 사용자가 만든 묶음은 남긴다.
            groups += (saved.groups ?? []).map(TabGroup.init)
            // 새 탭으로 시작하면 지난 탭은 닫은 탭으로 둔다. 보던 탭이 가장 먼저 되살아난다.
            let startsFresh = preferences.values.startsFresh
            let left = saved.tabs.enumerated().filter { startsFresh && $0.element.isPinned != true }
            for (index, tab) in left.filter({ $0.offset != saved.selected }) + left.filter({ $0.offset == saved.selected }) where tab.url != nil {
                closed.keep(.init(tab: tab, group: saved.groups?.first { $0.id == tab.group }, index: index))
            }
            for item in saved.tabs where !startsFresh || item.isPinned == true {
                let tab = attach(configurations[item.profile]!, item.profile, userRules)
                tab.restore(item)
                tab.group = groups.first { $0.id == item.group }
            }
            dropEmptyGroups()
            if isFirst, !tabs.isEmpty, !startsFresh { select(tabs[min(max(saved.selected, 0), tabs.count - 1)]) }
        }
        if selected == nil { firstBlank = open(nil, select: true) }
        // 앱을 켤 때 생긴 탭은 알리지 않는다.
        justOpened = nil
    }
}
