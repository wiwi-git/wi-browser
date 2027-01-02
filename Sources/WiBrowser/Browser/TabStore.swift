import AppKit
import Observation
import WebKit
import WiProtocol

/// 창 하나에 열린 탭의 목록과 순서, 선택. 창마다 하나씩 있다. 앱에 하나뿐인 것은 `BrowserData`에 있고 `store.history`처럼 바로 읽는다. 웹페이지가 알려 오는 일은 `TabEvents`가 받는다.
@MainActor @Observable @dynamicMemberLookup
final class TabStore {
    let data: BrowserData
    subscript<Value>(dynamicMember path: KeyPath<BrowserData, Value>) -> Value { data[keyPath: path] }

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
    /// 켤 때 보일 것이 없어 연 새 탭. 링크를 눌러 켰으면 여기에 연다.
    @ObservationIgnored private(set) weak var firstBlank: Tab?
    @ObservationIgnored let container = PaneContainer()
    @ObservationIgnored var pickFiles = Dialogs.pickFiles
    /// 사용자가 오른쪽 클릭 메뉴에서 번역을 골랐다.
    @ObservationIgnored var translate: (String) -> Void = { _ in }
    private var extensions: Extensions { data.extensions }
    /// 사용자의 탭이 모두 없어졌다. 없으면 빈 탭을 연다.
    @ObservationIgnored var didEmpty: (() -> Void)?
    /// 이 창을 앞으로 가져온다.
    @ObservationIgnored var comeForward: () -> Void = {}
    /// 전체 화면 영상이 끝나면 미룬 배치를 한다.
    @ObservationIgnored private var arrangesLater = false
    @ObservationIgnored private lazy var events = TabEvents(store: self)
    @ObservationIgnored private lazy var userRules = UserTabRules()

    init(data: BrowserData) {
        self.data = data
        data.join(self)
    }
    convenience init(paths: AppPaths = AppPaths()) { self.init(data: BrowserData(paths: paths)) }

    /// 사용자가 마지막으로 쓴 창.
    var front: TabStore { data.front ?? self }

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
        let tab = attach(data.configurations[profile]!, profile, rules ?? userRules)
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

    func dismissNotice() { justOpened = nil }

    /// 보이지 않는 탭도 숨기지 않고 선택된 탭 뒤에 둔다. 그래야 WebKit이 멈추지 않고 입력을 받는다.
    private func attach(_ configuration: WKWebViewConfiguration, _ profile: Profile, _ rules: any TabRules, at index: Int? = nil) -> Tab {
        let webView = profile == .ai || !rules.belongsToUser
            ? PageView(frame: container.bounds, configuration: configuration) : UserMenuWebView(frame: container.bounds, configuration: configuration)
        // 탭은 다른 창으로 옮겨 갈 수 있다. 일이 생긴 때에 든 창에 알린다.
        let tab = Tab(id: data.takeID(), webView: webView, profile: profile, rules: rules) { $0.store?.didChange($0) }
        webView.onTranslate = { [weak tab] in tab?.store?.translate($0) }
        webView.autoresizingMask = [.width, .height]
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        place(tab, at: index ?? tabs.count)
        extensions.didOpen(tab)
        data.saveSoon()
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
        data.recordVisit(tab)
        data.saveSoon()
        extensions.didChange(tab)
        data.reader.follow(tab)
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
        data.saveSoon()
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
                data.closed.add(.init(tab: tab.saved, group: tab.group?.saved, index: index))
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
        data.saveSoon()
    }

    /// 사용자의 탭을 AI에게 넘긴다.
    func lend(_ tab: Tab, rules: any TabRules) -> Tab { replace(tab, data.givenConfiguration, rules) }
    /// 넘긴 탭을 사용자에게 돌려준다.
    @discardableResult
    func returnToUser(_ tab: Tab) -> Tab { replace(tab, data.configurations[tab.profile]!, userRules) }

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
        data.readAloud.stop(for: tab.webView)
        data.floatingVideo.didClose(tab)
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
        data.certificates.allow(entry)
        tab.clearError()
        tab.webView.load(URLRequest(url: url))
    }

    // MARK: 정리

    var canReopen: Bool { !data.closed.isEmpty }
    /// 마지막에 닫은 탭을 있던 자리에 되살린다.
    func reopenClosed() {
        guard let last = data.closed.takeLast() else { return }
        let tab = attach(data.configurations[last.tab.profile]!, last.tab.profile, userRules, at: min(last.index, tabs.count))
        tab.restore(last.tab)
        if let group = last.group, !groups.contains(where: { $0.id == group.id }) { groups.append(TabGroup(group)) }
        tab.group = groups.first { $0.id == last.group?.id }
        select(tab)
    }

    func pin(_ tab: Tab, _ isPinned: Bool) {
        tab.isPinned = isPinned
        dropEmptyGroups()
        data.saveSoon()
    }
    /// nil이면 묶음에서 뺀다.
    func move(_ tab: Tab, to group: TabGroup?) {
        tab.group = group
        dropEmptyGroups()
        data.saveSoon()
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
        data.saveSoon()
        return true
    }
    func group(_ tab: Tab, named name: String) {
        let group = TabGroup(name: String(name.prefix(60)))
        groups.append(group)
        move(tab, to: group)
    }
    func rename(_ group: TabGroup, _ name: String) {
        group.name = String(name.prefix(60))
        data.saveSoon()
    }
    func collapse(_ group: TabGroup, _ isCollapsed: Bool) {
        group.isCollapsed = isCollapsed
        data.saveSoon()
    }
    /// 묶음만 없애고 탭은 남긴다.
    func ungroup(_ group: TabGroup) {
        for tab in tabs where tab.group === group { tab.group = nil }
        dropEmptyGroups()
        data.saveSoon()
    }
    private func dropEmptyGroups() { groups.removeAll { group in !tabs.contains { $0.group === group } } }

    // MARK: 복원

    func restore() {
        // 복원하기 전에 사용자가 연 탭이 있으면 보던 것을 그대로 둔다.
        let isFirst = tabs.isEmpty
        if let saved = data.takeSavedTabs() {
            // 그사이 사용자가 만든 묶음은 남긴다.
            groups += (saved.groups ?? []).map(TabGroup.init)
            // 새 탭으로 시작하면 지난 탭은 닫은 탭으로 둔다. 보던 탭이 가장 먼저 되살아난다.
            let startsFresh = data.preferences.values.startsFresh
            let left = saved.tabs.enumerated().filter { startsFresh && $0.element.isPinned != true }
            for (index, tab) in left.filter({ $0.offset != saved.selected }) + left.filter({ $0.offset == saved.selected }) where tab.url != nil {
                data.closed.keep(.init(tab: tab, group: saved.groups?.first { $0.id == tab.group }, index: index))
            }
            for item in saved.tabs where !startsFresh || item.isPinned == true {
                let tab = attach(data.configurations[item.profile]!, item.profile, userRules)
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
