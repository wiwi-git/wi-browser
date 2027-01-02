import AppKit
import Observation
import SwiftUI
import WebKit

/// 창과 그 안에 무엇이 보이는지. 메뉴와 버튼이 부르는 동작은 주제별로 `BrowserWindow+…`에 나눠 둔다.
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
    @ObservationIgnored private(set) lazy var input = WindowInput(self)
    @ObservationIgnored private(set) lazy var find = PageFind { [weak self] in self?.page }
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
    /// 시험에서 바꾼다.
    var defaultBrowser = DefaultBrowser()
    /// 값이 바뀌면 주소창에 커서를 둔다.
    private(set) var addressFocus = 0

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
        _ = input
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(placeCaptions), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    }

    var page: WKWebView? { store.selected?.webView }

    @objc func openHistory() { showsHistory = true }
    @objc func toggleBookmarks() { showsBookmarks.toggle() }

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

    @objc func toggleCaptions() {
        if store.captions.state == .off { store.captions.start() } else { store.captions.stop() }
    }
    @objc func placeCaptions() {
        // 다른 스페이스로 옮겼으면 그곳의 앱을 가리지 않게 숨긴다.
        let video = captionedFullscreen?.webView.window
        captionsFloat = video?.isOnActiveSpace == true
        if captionsFloat { captionPanel.show(on: video?.screen) } else { captionPanel.hide() }
    }

    @objc func toggleTranslator() {
        if translatorShown { return translator.hide() }
        widen(to: translatorNeeds)
        translator.show()
    }
    func translate(_ text: String) {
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
}

extension BrowserWindow {
    @objc func openFind() { find.open() }
    @objc func findNext() { find.next() }
    @objc func findPrevious() { find.previous() }
}

extension BrowserWindow: NSMenuItemValidation {
    /// 묻는 창이 떠 있는 동안 단축키가 그 뒤의 탭을 닫거나 바꾸지 않게 한다. AI는 언제든 멈출 수 있다.
    func validateMenuItem(_ item: NSMenuItem) -> Bool { window.attachedSheet == nil || item.action == #selector(pauseAll) }
}

extension BrowserWindow: NSWindowDelegate {
    func windowDidResize(_ notification: Notification) { measure() }
    /// 다른 앱에서 쓰는 마우스를 따라 뒤의 페이지가 움직이지 않게 한다.
    func windowDidResignKey(_ notification: Notification) { input.autoScroll.cancel() }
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
        input.stop()
        describer.close()
        if captionsFloat { captionPanel.hide() }
        // 누른 버튼이 아직 이 창 안에서 일하고 있을 수 있다.
        Task { window.contentView = nil }
    }
}
