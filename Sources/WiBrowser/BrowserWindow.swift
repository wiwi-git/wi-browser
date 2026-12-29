import AppKit
import Observation
import SwiftUI
import WebKit

/// 창과, 메뉴와 버튼이 부르는 동작.
@MainActor @Observable
final class BrowserWindow: NSObject {
    let store: TabStore
    @ObservationIgnored let window: NSWindow
    var showsSidebar = true
    var showsFind = false
    var findText = ""
    var findMissed = false
    /// 값이 바뀌면 주소창(또는 찾기 칸)에 커서를 둔다.
    private(set) var addressFocus = 0
    private(set) var findFocus = 0

    init(store: TabStore) {
        self.store = store
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 860),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered,
            defer: false)
        super.init()
        window.title = "wi-browser"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 640, height: 400)
        let host = NSHostingView(rootView: BrowserView(browser: self))
        host.sizingOptions = []
        host.safeAreaRegions = []
        window.contentView = host
        window.center()
        window.setFrameAutosaveName("main")
    }

    private var page: WKWebView? { store.selected?.webView }

    func go(_ text: String) {
        guard let tab = store.selected, let url = AddressInput.url(from: text) else { return NSSound.beep() }
        tab.loadError = nil
        tab.webView.load(URLRequest(url: url))
        window.makeFirstResponder(tab.webView)
    }

    @objc func newTab() {
        store.open(nil, select: true)
        addressFocus += 1
    }
    @objc func newAITab() {
        store.open(nil, profile: .ai, select: true)
        addressFocus += 1
    }
    @objc func closeTab() { if let tab = store.selected { store.close(tab) } }
    @objc func focusAddress() { addressFocus += 1 }
    @objc func toggleSidebar() { showsSidebar.toggle() }
    @objc func back() { page?.goBack() }
    @objc func forward() { page?.goForward() }
    @objc func reload() {
        guard let tab = store.selected else { return }
        // 열지 못한 페이지는 새로고침할 문서가 없으므로 주소를 다시 연다.
        if tab.loadError != nil, let url = tab.shownURL { tab.webView.load(URLRequest(url: url)) } else { tab.webView.reload() }
        tab.loadError = nil
    }
    @objc func stop() { page?.stopLoading() }
    @objc func zoomIn() { page.map { $0.pageZoom = min($0.pageZoom * 1.1, 3) } }
    @objc func zoomOut() { page.map { $0.pageZoom = max($0.pageZoom / 1.1, 0.5) } }
    @objc func zoomReset() { page?.pageZoom = 1 }
    @objc func nextTab() { step(1) }
    @objc func previousTab() { step(-1) }
    private func step(_ offset: Int) {
        let tabs = store.tabs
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
    }
}
