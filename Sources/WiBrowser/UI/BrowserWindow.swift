import AppKit
import Observation
import SwiftUI
import WebKit

/// 창과, 메뉴와 버튼이 부르는 동작.
@MainActor @Observable
final class BrowserWindow: NSObject {
    let agents: Agents
    /// 이 창의 탭.
    let store: TabStore
    /// 첫 창. 자기가 첫 창이면 nil이다.
    @ObservationIgnored private(set) weak var first: BrowserWindow?
    /// 첫 창 말고 열린 창.
    @ObservationIgnored private(set) var others: [BrowserWindow] = []
    @ObservationIgnored let tabGhost = TabGhost()
    /// 확장의 창을 붙일 자리.
    @ObservationIgnored weak var popupAnchor: NSView?
    /// 창이 닫혔다. 앱을 가렸거나 최소화한 것과 구별한다.
    @ObservationIgnored private(set) var isClosed = false
    /// 그 자리에서 다른 창에 가리지 않았는지. 테스트에서는 바꿔 끼운다.
    @ObservationIgnored lazy var isUncovered: (NSPoint) -> Bool = { [window] in
        NSWindow.windowNumber(at: $0, belowWindowWithWindowNumber: 0) == window.windowNumber
    }
    @ObservationIgnored let window: NSWindow
    var showsTabBar = true
    var showsFind = false
    var showsSettings = false
    /// 창의 알림은 설정에 가려지므로 설정에도 보인다.
    private(set) var defaultAnswer: Notice?
    /// 다시 열면 보던 곳이 나온다.
    var settingsPage = SettingsPage.general
    @ObservationIgnored private var afterSettings: (() -> Void)?
    var showsActivityHistory = false
    var showsTabFinder = false
    var showsHistory = false
    var showsBookmarks = false {
        didSet {
            // 찾기 칸에 있던 커서는 패널과 함께 사라지지 않게 페이지로 돌려보낸다.
            if !showsBookmarks, searchesBookmarks { window.makeFirstResponder(page) }
        }
    }
    /// 북마크 찾기 칸에 커서가 있다.
    @ObservationIgnored var searchesBookmarks = false
    let suggestions = AddressSuggestions()
    let hints = Hints()
    @ObservationIgnored let connections: Connections
    let security: SecurityUpdates
    let translator: Translator
    let describer: ScreenDescriber
    /// nil이면 AI가 연결됐을 때 저절로 보인다.
    private var activityChoice: Bool?
    static let bookmarksWidth = 250.0, translatorWidth = 410.0, activityWidth = 270.0
    /// 창의 너비. 옮길 때마다 화면을 다시 짜지 않게 20씩 끊는다.
    private var width = 1280.0
    private var isWide: Bool { width >= 860 }
    /// 번역과 AI 활동을 함께 놓아도 페이지가 보이는 너비.
    private var fitsBoth: Bool { width >= 1220 }
    /// 번역을 놓아도 페이지가 보이는 너비.
    private var translatorNeeds: Double { showsBookmarks ? 960 : 860 }
    @ObservationIgnored private var monitor: Any?
    /// 테스트에서는 바꿔 끼운다.
    @ObservationIgnored lazy var askName: (_ title: String, _ current: String) async -> String? = { [window] in
        await Dialogs.name($0, $1, button: "확인", in: window)
    }
    @ObservationIgnored lazy var askKeyword: (_ title: String, _ current: String) async -> String? = { [window] in
        await Dialogs.text($0, $1, button: "확인", in: window)
    }
    @ObservationIgnored lazy var confirm: (_ title: String, _ info: String, _ button: String) async -> Bool = { [window] in
        await Dialogs.confirm($0, $1, button: $2, in: window)
    }
    @ObservationIgnored private(set) lazy var captionPanel = CaptionPanel(captions: store.captions, hints: hints)
    /// 자막이 전체 화면 영상 위에 떠 있다. 그동안 창 안의 자막은 숨긴다.
    private(set) var captionsFloat = false
    /// 전체 화면으로 보면서 자막을 켰으면 그 탭.
    var captionedFullscreen: Tab? { store.captions.state == .off ? nil : store.tabs.first(where: \.isFullscreen) }
    var translatorShown: Bool { width >= translatorNeeds && translator.isShown }
    var activityShown: Bool { isWide && (fitsBoth || !translatorShown) && (activityChoice ?? (first == nil && !agents.sessions.isEmpty)) }
    /// 메뉴나 단축키로 시킨 일을 하지 못한 이유.
    var notice: Notice?
    @ObservationIgnored let autoScroll = AutoScroll()
    /// 시험에서 바꾼다.
    var defaultBrowser = DefaultBrowser()
    var findText = ""
    var findMissed = false
    /// 값이 바뀌면 주소창(또는 찾기 칸)에 커서를 둔다.
    private(set) var addressFocus = 0
    private(set) var findFocus = 0

    /// `first`를 주면 창을 하나 더 연다.
    init(agents: Agents, beside first: BrowserWindow? = nil) {
        self.agents = agents
        self.first = first
        store = first.map { TabStore(data: $0.store.data) } ?? agents.store
        connections = first?.connections ?? Connections(paths: agents.store.paths)
        security = first?.security ?? SecurityUpdates(paths: agents.store.paths)
        translator = Translator(paths: agents.store.paths)
        describer = ScreenDescriber(paths: agents.store.paths)
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 860),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered,
            defer: false)
        super.init()
        applyAppearance()
        window.title = "wi browser"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 640, height: 400)
        let host = NSHostingView(rootView: BrowserView(browser: self))
        host.sizingOptions = []
        host.safeAreaRegions = []
        window.contentView = host
        window.center()
        // 테스트와 개발용 실행이 사용자의 창 크기를 읽거나 바꾸지 않게 한다.
        if !store.paths.isTest, first == nil { window.setFrameAutosaveName("main") }
        window.delegate = self
        measure()
        translator.openElsewhere = { [weak self] in self?.store.open($0, select: true) }
        store.translate = { [weak self] in self?.translate($0) }
        store.comeForward = { [weak self] in
            guard let window = self?.window, !window.isKeyWindow else { return }
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
        if let first {
            first.others.append(self)
            store.didEmpty = { [weak self] in
                guard let window = self?.window else { return }
                // 묻는 창을 둔 채 닫으면 답을 기다리는 페이지가 멈춘다.
                if let sheet = window.attachedSheet { window.endSheet(sheet, returnCode: .cancel) }
                window.close()
            }
        } else {
            store.extensions.showPopup = { [weak self] popover in
                guard let view = self?.front.popupAnchor, view.window != nil else { return }
                popover.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
            }
            agents.didStayOnSite = { [weak self] in self?.explainStaying($0, $1) }
        }
        watchUserInput()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(placeCaptions), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    }

    private var page: WKWebView? { store.selected?.webView }

    func go(_ text: String) {
        let url = AddressInput.url(from: text, search: store.preferences.values.search) { store.bookmarks.named($0)?.url }
        guard var tab = store.selected, let url else {
            return notice = Notice("열 수 없는 주소입니다. 주소나 검색할 말을 다시 확인해 주세요.")
        }
        // 넘긴 탭에서 직접 다른 곳으로 가려면 먼저 되찾는다.
        if tab.isGiven { tab = agents.takeBack(tab) }
        notice = nil
        tab.clearError()
        tab.webView.load(URLRequest(url: url))
        window.makeFirstResponder(tab.webView)
    }

    @objc func openHistory() { showsHistory = true }
    @objc func toggleBookmarks() { showsBookmarks.toggle() }
    /// 보고 있는 페이지. 열지 못한 화면에서는 주소창과 다른 앞 페이지가 남아 있을 수 있어 뺀다.
    var bookmarkable: (url: URL, title: String)? {
        guard let tab = store.selected, tab.loadError == nil, let url = tab.url, url.recordable != nil else { return nil }
        return (url, tab.title)
    }
    @objc func toggleBookmark() {
        guard let page = bookmarkable else { return notice = Notice("이 페이지는 북마크에 넣을 수 없습니다.") }
        report(store.bookmarks.toggle(page.url, title: page.title))
    }

    /// 다른 앱에서 누른 링크. 웹 주소만 받는다.
    func openFromOtherApp(_ urls: [URL]) {
        let pages = urls.filter { ["http", "https"].contains($0.scheme?.lowercased()) }
        guard !pages.isEmpty else { return }
        var rest = pages[...]
        if let blank = store.firstBlank, blank === store.selected, blank.isBlank, let first = rest.popFirst() { go(first.absoluteString) }
        for url in rest { store.open(url, select: true) }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    /// 바꿀지는 macOS가 사용자에게 다시 묻는다.
    @objc func becomeDefault() {
        defaultBrowser.refresh()
        guard !defaultBrowser.isDefault else { return notice = Notice("이미 기본 브라우저입니다.") }
        guard defaultBrowser.isSupported else { return notice = Notice("개발용 앱은 기본 브라우저로 쓸 수 없습니다. 설치한 앱에서 바꿔 주세요.") }
        guard !defaultBrowser.isAsking else { return }
        Task {
            defaultAnswer = switch await defaultBrowser.become() {
            case .done: Notice("기본 브라우저로 정했습니다.")
            case .refused: Notice("기본 브라우저를 바꾸지 않았습니다.")
            case .partly: Notice("일부 주소는 아직 다른 앱이 엽니다. 다시 한번 눌러 주세요.")
            }
            notice = defaultAnswer
        }
    }

    /// AI가 쓰는 탭은 건드리지 않고 새 탭에 연다.
    func openFromLibrary(_ url: URL) {
        showsHistory = false
        if store.selected?.rules.belongsToUser == true { go(url.absoluteString) } else { store.open(url, select: true) }
    }

    /// 탭을 넘길 수 있는 AI.
    var receivers: [Session] { agents.sessions.filter { $0.connected && $0.admitted == true } }

    func give(_ tab: Tab, to session: Session) async {
        guard agents.canGive(tab), let host = tab.url?.host() else {
            return notice = Notice("이 탭은 AI에게 넘길 수 없습니다. 웹페이지가 열린 내 탭만 넘길 수 있습니다.")
        }
        let isSure = await confirm(
            "이 탭을 \(session.label)에게 넘길까요?",
            "\(host)에 로그인되어 있으면 AI도 그 화면을 읽고 조작할 수 있습니다. 결제나 삭제 같은 위험한 일은 그대로 먼저 묻습니다.\n\nAI는 \(host) 밖으로 나가지 못합니다. 페이지를 다시 열기 때문에 쓰던 글이 사라지거나, 사이트에 따라 로그인이 풀릴 수 있습니다."
                + (tab.isFormResult ? "\n\n지금 화면은 양식을 보낸 결과라, 넘기면 다시 볼 수 없습니다." : ""),
            "넘기기")
        // 묻는 동안 다른 사이트로 옮겨 갔으면 허락한 것과 다르다.
        guard isSure else { return }
        let isElsewhere = tab.store !== agents.store
        guard tab.url?.host() == host, agents.give(tab, to: session) != nil else {
            return notice = Notice("그사이 페이지나 연결이 바뀌어 넘기지 않았습니다.")
        }
        // 이 창은 마지막 탭을 넘기면 닫힌다. 탭이 간 첫 창에서 알린다.
        if isElsewhere { (first ?? self).notice = Notice("넘긴 탭을 AI의 탭이 모인 이 창으로 옮겼습니다.") }
        Announcer.say("\(session.label)에게 넘겼습니다")
    }
    /// 보고 있는 탭이 움직이지 않은 이유와 할 일을 알린다.
    private func explainStaying(_ session: Session, _ host: String) {
        guard let tab = store.selected, tab.isGiven, tab.owner === session else { return }
        notice = Notice("\(session.label)에게 넘긴 탭이라 \(host)(으)로 가지 않았습니다. 직접 가려면 주소창의 ‘되찾기’를 누르세요.")
    }
    func takeBack(_ tab: Tab) {
        agents.takeBack(tab)
        Announcer.say("탭을 되찾았습니다")
    }

    /// 커서는 새 탭 화면의 검색칸이 가져간다.
    @objc func newTab() { store.open(nil, select: true) }
    @objc func newAITab() { store.open(nil, profile: .ai, select: true) }
    @objc func closeTab() {
        guard let tab = store.selected else { return }
        // 고정한 탭은 실수로 닫지 않게 한다.
        if tab.isPinned, tab.rules.isUsersTab { return notice = Notice("고정한 탭입니다. 닫으려면 탭 줄에서 그 탭을 오른쪽 클릭하세요.") }
        store.close(tab)
    }
    @objc func reopenTab() {
        if store.canReopen { store.reopenClosed() } else { notice = Notice("다시 열 탭이 없습니다.") }
    }
    @objc func findTab() { showsTabFinder = true }
    @objc func togglePin() {
        guard let tab = store.selected, tab.rules.belongsToUser else { return notice = Notice("내 탭만 고정할 수 있습니다.") }
        store.pin(tab, !tab.isPinned)
        Announcer.say(tab.isPinned ? "탭을 고정했습니다" : "고정을 풀었습니다")
    }
    @objc func groupTab() {
        guard let tab = store.selected, tab.rules.belongsToUser else { return notice = Notice("내 탭만 묶을 수 있습니다.") }
        Task { await newGroup(with: tab) }
    }
    @objc func ungroupTab() {
        guard let tab = store.selected, tab.group != nil else { return notice = Notice("묶음에 든 탭이 아닙니다.") }
        store.move(tab, to: nil)
        Announcer.say("묶음에서 뺐습니다")
    }
    func newGroup(with tab: Tab) async {
        guard let name = await askName("새 탭 묶음의 이름", "") else { return }
        // 묻는 동안 페이지가 탭을 닫았을 수 있다.
        guard store.tabs.contains(where: { $0 === tab }) else { return notice = Notice("그사이 탭이 닫혀 묶지 않았습니다.") }
        store.group(tab, named: name)
    }
    func rename(_ group: TabGroup) async {
        if let name = await askName("탭 묶음의 이름", group.name) { store.rename(group, name) }
    }
    @objc func focusAddress() { addressFocus += 1 }
    @objc func toggleTabBar() { showsTabBar.toggle() }
    @objc func openSettings() { showsSettings = true }
    func showSettings(_ page: SettingsPage) {
        settingsPage = page
        showsSettings = true
    }
    /// 시트 두 개가 함께 뜰 수 없어, 설정이 닫힌 뒤에 `next`를 한다.
    func leaveSettings(then next: @escaping () -> Void) {
        afterSettings = next
        showsSettings = false
    }
    func didLeaveSettings() {
        afterSettings?()
        afterSettings = nil
    }
    /// 창뿐 아니라 메뉴와 떠 있는 창까지 함께 바뀌게 앱에 정한다.
    func setAppearance(_ appearance: Preferences.Appearance) {
        store.preferences.set(\.appearance, appearance)
        applyAppearance()
    }
    private func applyAppearance() {
        NSApplication.shared.appearance = switch store.preferences.values.appearance {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
    @objc func openConnections() { showSettings(.connections) }
    @objc func openExtensions() { showSettings(.extensions) }
    func runExtension(_ id: String) {
        becomeFront()
        if let tab = store.selected { store.extensions.run(id, in: tab) }
    }
    func openExtensionOptions(_ id: String) {
        showsSettings = false
        store.extensions.openOptions(id)
    }
    @objc func openActivityHistory() { showsActivityHistory = true }
    @objc func toggleActivity() {
        let show = !activityShown
        activityChoice = show
        if show { widen() }
        // 좁은 창에서는 하나만 보인다. 나중에 연 것을 보인다.
        if show, !fitsBoth { translator.hide() }
    }

    /// 보고 있는 페이지를 읽는다. 이미 읽고 있으면 멈추거나 이어 읽는다.
    @objc func readAloud() {
        let readAloud = store.readAloud
        // 읽을 것이 없는 새 탭에서는 다른 탭의 읽기를 멈추거나 잇는다.
        if readAloud.isOn(store.selected) || store.selected?.isBlank != false { return readAloud.toggle() }
        for browser in all { browser.describer.stopSpeaking() }
        if let tab = store.selected { Task { await readAloud.start(tab) } }
    }
    @objc func stopReading() { store.readAloud.stop() }

    @objc func toggleCaptions() {
        if store.captions.state == .off { store.captions.start() } else { store.captions.stop() }
    }
    @objc func toggleFloatingVideo() {
        Task {
            switch await store.floatingVideo.toggle(store.selected) {
            case .opened: Announcer.say("영상을 작은 창으로 띄웠습니다")
            case .closed: Announcer.say("작은 창을 닫았습니다")
            case .busy: break
            case .noVideo: notice = Notice("작은 창으로 띄울 영상이 없습니다. 내 탭에서 영상을 재생한 뒤 다시 눌러 주세요.")
            case .refused: notice = Notice("이 영상은 작은 창으로 띄우지 못했습니다.")
            }
        }
    }
    @objc func placeCaptions() {
        // 다른 스페이스로 옮겼으면 그곳의 앱을 가리지 않게 숨긴다.
        let video = captionedFullscreen?.webView.window
        captionsFloat = video?.isOnActiveSpace == true
        if captionsFloat { captionPanel.show(on: video?.screen) } else { captionPanel.hide() }
    }
    @objc func describeScreen() {
        if describer.state != .hidden { return describer.close() }
        if let tab = store.selected { describer.describe(tab) }
    }
    func speakDescription() {
        // 두 목소리가 겹치지 않게 한다.
        store.readAloud.stop()
        for browser in all where browser !== self { browser.describer.stopSpeaking() }
        describer.speak()
    }

    @objc func toggleReader() {
        guard let tab = store.selected else { return }
        // 읽던 문장은 바뀌는 화면에 없다.
        store.readAloud.stop(for: tab.webView)
        if store.reader.isOn(tab) {
            store.reader.close(tab)
            return Announcer.say("원래 페이지")
        }
        Task {
            await store.reader.open(tab)
            guard tab.readerURL != nil else { return }
            Announcer.say("본문 크게 보기")
            // 화살표와 스페이스로 바로 넘길 수 있게 한다.
            if tab === store.selected { window.makeFirstResponder(tab.webView) }
        }
    }
    func setReaderTheme(_ theme: Reader.Theme) {
        store.reader.change(.init(size: store.reader.style.size, theme: theme), in: store.allTabs)
    }

    @objc func toggleTranslator() {
        if translatorShown { return translator.hide() }
        widen(to: translatorNeeds)
        translator.show()
    }
    @objc func translateSelection() {
        guard let text = (page as? UserMenuWebView)?.selectedText else {
            return notice = Notice("페이지에서 번역할 글을 먼저 골라 주세요.")
        }
        notice = nil
        translate(text)
    }
    private func translate(_ text: String) {
        widen(to: translatorNeeds)
        translator.translate(text)
    }
    func openTranslatorInTab() {
        store.open(translator.addressWithoutText, select: true)
        translator.hide()
    }

    private func widen(to least: Double = 860) {
        if width < least { window.setContentSize(NSSize(width: 980, height: window.contentLayoutRect.height)) }
    }
    private func measure() {
        let new = (window.frame.width / 20).rounded(.down) * 20
        if new != width { width = new }
    }
    @objc func pauseAll() {
        for session in agents.sessions where session.connected { agents.pause(session, "일시정지") }
    }

    /// 사용자가 AI 탭을 누르거나 글을 치면 그 AI를 멈춘다. AI의 입력은 웹뷰로 바로 가므로 여기를 지나지 않는다.
    private func watchUserInput() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [
            .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp, .scrollWheel, .keyDown, .keyUp,
        ]) {
            [weak self] event in
            MainActor.assumeIsolated {
                // 페이지가 쓰지 않은 AI의 키를 WebKit이 돌려보낸 것. 주소창 등 다른 칸에 들어가지 않게 버린다.
                if event.type == .keyDown || event.type == .keyUp, InputDriver.isOurs(event) { return true }
                guard let self else { return false }
                if self.scrollsByMouse(event) || self.goesByMouse(event) { return true }
                guard ![.rightMouseUp, .otherMouseDown, .otherMouseUp, .scrollWheel].contains(event.type) else { return false }
                if event.type != .keyUp { self.hints.hide() }
                if self.isExtraClick(event) { return true }
                if event.type == .keyDown, self.first == nil { self.agents.userFocus.reclaim(in: self.window, unless: self.page) }
                self.chooseSide(event)
                self.noticeUser(event)
                return false
            } ? nil : event
        }
    }

    /// 마우스 옆의 뒤로, 앞으로 버튼. 맥의 WebKit은 처리하지 않는다. 나눈 화면에서는 마우스가 있는 쪽이 움직인다.
    private func goesByMouse(_ event: NSEvent) -> Bool {
        let isBack = event.buttonNumber(is: 3)
        guard event.window === window, isBack || event.buttonNumber(is: 4) else { return false }
        // 놓는 것도 페이지에 보내지 않는다.
        guard event.type == .otherMouseDown, window.attachedSheet == nil else { return true }
        hints.hide()
        // 오류나 새 탭처럼 앱이 덮은 화면 위에서도 그쪽을 고르게, 뷰가 아니라 자리로 본다.
        if let web = store.beside?.webView, web.window === window, web.bounds.contains(web.convert(event.locationInWindow, from: nil)), let beside = store.beside {
            store.select(beside)
        }
        noticeUser(event)
        if isBack { back() } else { forward() }
        return true
    }

    private func scrollsByMouse(_ event: NSEvent) -> Bool {
        guard event.window === window || autoScroll.isOn else { return false }
        let hit = event.type == .otherMouseDown ? window.contentView?.superview?.hitTest(event.locationInWindow) : nil
        let tab = hit.flatMap { hit in store.panes.first { hit.isDescendant(of: $0.webView) } }, wasLoading = tab?.isLoading == true
        /// AI가 뒤에서 여닫는 탭은 세지 않는다.
        func count() -> Int { store.tabs.count { $0.rules.belongsToUser } }
        let before = count()
        return autoScroll.handle(event, over: tab?.webView) { [weak self] in
            // 휠 버튼으로 링크를 열었거나, 다른 탭이나 페이지로 갔으면 움직이지 않는다.
            guard let self, let tab, wasLoading || !tab.isLoading else { return false }
            return window.isVisible && window.attachedSheet == nil && count() == before && store.panes.contains { $0 === tab }
        }
    }

    /// 승인 버튼을 두 번 누르면 첫 클릭에 막대가 사라진다. 두 번째 클릭이 그 자리의 페이지를 누르지 않게 버린다.
    private func isExtraClick(_ event: NSEvent) -> Bool {
        (event.type == .leftMouseDown || event.type == .leftMouseUp) && event.window === window && event.clickCount > 1
            && Date.now.timeIntervalSince(agents.approvals.lastAnswer) < NSEvent.doubleClickInterval + 0.3
    }

    /// 나눠 보는 옆 화면을 누르면 그쪽을 고른다. 주소창과 단축키가 그쪽에 쓰인다.
    private func chooseSide(_ event: NSEvent) {
        // 새 탭이나 오류처럼 앱이 덮은 화면은 `PaneCovers`가 고른다.
        if let beside = store.beside, target(of: event)?.isDescendant(of: beside.webView) == true { store.select(beside) }
    }

    /// 이 입력을 받을 뷰. 메뉴의 단축키는 뺀다.
    private func target(of event: NSEvent) -> NSView? {
        guard event.window === window else { return nil }
        return switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: window.contentView?.superview?.hitTest(event.locationInWindow)
        case .keyDown: event.modifierFlags.contains(.command) ? nil : window.firstResponder as? NSView
        default: nil
        }
    }

    /// `tab`을 옆에 보인다. 내 탭은 왼쪽에, AI의 탭은 오른쪽에 둔다.
    func showBeside(_ tab: Tab) {
        store.split(with: tab, onLeft: tab.owner == nil && store.selected?.owner != nil)
    }

    /// 나눠 보는 다른 쪽을 고른다.
    @objc func switchSide() {
        guard let beside = store.beside else { return notice = Notice("화면을 나눴을 때만 쓸 수 있습니다.") }
        store.select(beside)
        Announcer.say(beside.label)
    }

    /// 옆에 보일 탭을 골라 나누거나, 나눈 것을 끝낸다.
    @objc func toggleSplit() {
        if store.beside != nil {
            store.unsplit()
            return Announcer.say("화면 나누기를 끝냈습니다")
        }
        guard let selected = store.selected else { return }
        if selected.owner != nil {
            showBeside(store.tabs.last { $0.owner == nil } ?? store.open(nil, select: false))
        } else {
            let working = agents.sessions.last { $0.connected && $0.currentTab?.store === store }?.currentTab
            showBeside(working ?? store.tabs.last { $0 !== selected } ?? store.open(nil, select: false))
        }
        store.dismissNotice()
        if let beside = store.beside { Announcer.say("\(beside.label)을(를) 옆에 엽니다") }
    }

    private func noticeUser(_ event: NSEvent) {
        // 고른 탭이 아니라 입력을 실제로 받는 탭의 AI를 멈춘다.
        guard let target = target(of: event), let session = store.tabs.first(where: { target.isDescendant(of: $0.webView) })?.owner,
            session.connected, session.handover == nil, !session.isPaused
        else { return }
        agents.pause(session, "사용자가 조작함")
    }

    @objc func back() {
        if let tab = store.selected, tab.page.isUnsafe { return tab.page.leaveUnsafe() }
        if !leaveGivenSite(to: page?.backForwardList.backItem) { page?.goBack() }
    }
    @objc func forward() { if !leaveGivenSite(to: page?.backForwardList.forwardItem) { page?.goForward() } }
    /// 넘긴 탭에서 사용자가 다른 사이트로 가려 하면 먼저 되찾는다.
    private func leaveGivenSite(to item: WKBackForwardListItem?) -> Bool {
        guard let item, store.selected?.ai?.staysOnSite(item.url) == false else { return false }
        go(item.url.absoluteString)
        return true
    }
    @objc func reload() {
        guard let tab = store.selected else { return }
        // 열지 못한 페이지는 새로고침할 문서가 없으므로 주소를 다시 연다.
        if tab.loadError != nil, let url = tab.shownURL { tab.webView.load(URLRequest(url: url)) } else { tab.webView.reload() }
        tab.clearError()
    }
    @objc func stop() { page?.stopLoading() }
    @objc func zoomIn() { zoom(1) }
    @objc func zoomOut() { zoom(-1) }
    @objc func zoomReset() { zoom(nil) }
    /// 본문을 크게 보는 동안에는 그 글자 크기를 바꾼다. nil이면 처음 크기로 돌린다.
    private func zoom(_ step: Int?) {
        guard let tab = store.selected else { return }
        if tab.showsReader {
            let reader = store.reader
            if let step { reader.resize(step, in: store.allTabs) } else { reader.change(.init(theme: reader.style.theme), in: store.allTabs) }
            return Announcer.say("글자 크기 \(Int(reader.style.size))")
        }
        store.siteZoom.step(step, in: tab, of: store.allTabs)
        store.reader.refresh(store.allTabs)
        Announcer.say("확대 \(Int((tab.webView.pageZoom * 100).rounded()))%")
    }
    @objc func nextTab() { step(1) }
    @objc func previousTab() { step(-1) }
    private func step(_ offset: Int) {
        let tabs = store.ordered
        guard let index = tabs.firstIndex(where: { $0 === store.selected }) else { return }
        store.select(tabs[(index + offset + tabs.count) % tabs.count])
    }

    @objc func openFind() {
        showsFind = true
        findFocus += 1
    }
    @objc func findNext() { Task { await find() } }
    @objc func findPrevious() { Task { await find(backwards: true) } }
    func closeFind() {
        showsFind = false
        findMissed = false
        window.makeFirstResponder(page)
    }
    func find(backwards: Bool = false) async {
        guard let page, !findText.isEmpty else { return }
        let configuration = WKFindConfiguration()
        configuration.backwards = backwards
        configuration.wraps = true
        findMissed = (try? await page.find(findText, configuration: configuration))?.matchFound != true
        // 다시 찾아도 없으면 그때마다 알린다.
        if findMissed { Announcer.say("찾는 글이 없습니다") }
    }
}

extension BrowserWindow: NSMenuItemValidation {
    /// 묻는 창이 떠 있는 동안 단축키가 그 뒤의 탭을 닫거나 바꾸지 않게 한다. AI는 언제든 멈출 수 있다.
    func validateMenuItem(_ item: NSMenuItem) -> Bool { window.attachedSheet == nil || item.action == #selector(pauseAll) }
}

extension BrowserWindow: NSWindowDelegate {
    func windowDidResize(_ notification: Notification) { measure() }
    /// 다른 앱에서 쓰는 마우스를 따라 뒤의 페이지가 움직이지 않게 한다.
    func windowDidResignKey(_ notification: Notification) { autoScroll.cancel() }
    func windowDidBecomeKey(_ notification: Notification) { becomeFront() }
    /// 첫 창에는 AI의 탭이 있다. 다른 창이 남아 있으면 그 창의 탭을 이어받고 남는다.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let last = others.last else { return true }
        // 묻는 창이 떠 있는 창은 이어받을 수 없다.
        let ready = others.filter { $0.window.attachedSheet == nil }
        if let heir = ready.last(where: { $0 === front }) ?? ready.last { succeed(heir) } else {
            notice = Notice("다른 창이 답을 기다리고 있어 닫지 않았습니다. 그 창에 먼저 답해 주세요.")
            last.window.makeKeyAndOrderFront(nil)
        }
        return false
    }
    func windowWillClose(_ notification: Notification) {
        isClosed = true
        guard let first else { return }
        let wasFront = store.front === store
        store.didEmpty = {}
        // 고정한 탭은 실수로 닫지 않게 첫 창으로 보낸다. 하나를 옮기지 못해도 나머지는 옮긴다.
        for tab in store.pinned { store.move([tab], to: first.store) }
        store.close(store.tabs)
        store.data.leave(store)
        first.others.removeAll { $0 === self }
        // 뒤에 있던 창이 닫혔으면 쓰던 창은 그대로다.
        if wasFront { first.becomeFront() }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        describer.close()
        if captionsFloat { captionPanel.hide() }
        // 누른 버튼이 아직 이 창 안에서 일하고 있을 수 있다.
        Task { window.contentView = nil }
    }
}
