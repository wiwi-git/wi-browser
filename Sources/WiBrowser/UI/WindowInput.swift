import AppKit
import WebKit

/// 창에 들어오는 사용자의 마우스와 키를 페이지보다 먼저 본다.
@MainActor
final class WindowInput {
    /// 창이 이것을 갖고 있으므로 늘 살아 있다.
    private unowned let browser: BrowserWindow
    let autoScroll = AutoScroll()
    private var monitor: Any?
    private var window: NSWindow { browser.window }
    private var store: TabStore { browser.store }
    private var agents: Agents { browser.agents }

    /// 사용자가 AI 탭을 누르거나 글을 치면 그 AI를 멈춘다. AI의 입력은 웹뷰로 바로 가므로 여기를 지나지 않는다.
    init(_ browser: BrowserWindow) {
        self.browser = browser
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
                if event.type != .keyUp { self.browser.hints.hide() }
                if self.isExtraClick(event) { return true }
                if event.type == .keyDown, self.browser.first == nil { self.agents.userFocus.reclaim(in: self.window, unless: self.browser.page) }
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
        browser.hints.hide()
        // 오류나 새 탭처럼 앱이 덮은 화면 위에서도 그쪽을 고르게, 뷰가 아니라 자리로 본다.
        if let web = store.beside?.webView, web.window === window, web.bounds.contains(web.convert(event.locationInWindow, from: nil)), let beside = store.beside {
            store.select(beside)
        }
        noticeUser(event)
        if isBack { browser.back() } else { browser.forward() }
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

    private func noticeUser(_ event: NSEvent) {
        // 고른 탭이 아니라 입력을 실제로 받는 탭의 AI를 멈춘다.
        guard let target = target(of: event), let session = store.tabs.first(where: { target.isDescendant(of: $0.webView) })?.owner,
            session.connected, session.handover == nil, !session.isPaused
        else { return }
        agents.pause(session, "사용자가 조작함")
    }

    /// 창을 닫았다.
    func stop() {
        autoScroll.cancel()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
