import AppKit
import Testing
import WebKit

@testable import WiBrowser

/// 화면 나누기.
extension BrowserTests {
    private func press(at point: CGPoint) {
        let window = browser.window
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.sendEvent(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
    }

    @Test func 두_탭을_나란히_보고_한쪽을_닫으면_남은_쪽이_커진다() {
        browser.window.contentView?.layoutSubtreeIfNeeded()
        let mine = store.selected!, area = store.container
        let ai = agents.open(nil, for: Session(id: 1))
        #expect(mine.webView.frame == area.bounds)
        store.split(with: ai)
        #expect(store.panes.map(\.id) == [mine.id, ai.id] && store.selected === mine)
        #expect(mine.webView.frame.maxX + PaneContainer.dividerWidth == ai.webView.frame.minX && ai.webView.frame.maxX == area.bounds.maxX)
        #expect(abs(mine.webView.frame.width - ai.webView.frame.width) <= 1)
        store.resizeSplit(0.3)
        #expect(mine.webView.frame.width < ai.webView.frame.width)
        store.resizeSplit(0.01)
        #expect(mine.webView.frame.width > 100, "너무 좁아지지 않는다")

        // 옆의 탭을 고르면 자리는 그대로다. 다른 탭을 고르면 고른 쪽만 바뀐다.
        store.select(ai)
        #expect(store.panes.map(\.id) == [mine.id, ai.id] && store.beside === mine)
        store.select(mine)
        let third = store.open(nil, select: true)
        #expect(store.panes.map(\.id) == [third.id, ai.id])
        #expect(area.subviews.suffix(3).first === third.webView, "보이는 탭이 앞에 온다")
        #expect(mine.webView.frame == area.bounds, "뒤의 탭은 전체 크기다")

        browser.window.setContentSize(NSSize(width: 1000, height: 700))
        browser.window.contentView?.layoutSubtreeIfNeeded()
        #expect(ai.webView.frame.maxX == area.bounds.maxX && ai.webView.frame.height == area.bounds.height)
        store.close(third)
        #expect(store.panes.map(\.id) == [ai.id] && ai.webView.frame == area.bounds)
        store.split(with: mine)
        store.close(mine)
        #expect(store.beside == nil && ai.webView.frame == area.bounds)
    }

    @Test func 나누기_단추는_AI의_탭을_오른쪽에_둔다() {
        let mine = store.selected!, session = Session(id: 1)
        agents.join(session)
        let ai = agents.open(nil, for: session)
        session.currentTab = ai
        browser.toggleSplit()
        #expect(store.panes.map(\.id) == [mine.id, ai.id])
        browser.toggleSplit()
        #expect(store.beside == nil)
        store.select(ai)
        browser.toggleSplit()
        #expect(store.panes.map(\.id) == [mine.id, ai.id] && store.selected === ai)
    }

    @Test func 옆_화면을_누르면_그쪽을_고른다() async throws {
        let page = "<title>안 눌림</title><body style='margin:0'><button style='width:100%;height:600px' onclick=\"document.title='눌림'\">큰 단추</button>"
        let server = try await TestServer(["/": (html, page)])
        browser.window.contentView?.layoutSubtreeIfNeeded()
        let mine = store.selected!, other = store.open(server.url("/"), select: false)
        mine.webView.load(URLRequest(url: server.url("/")))
        store.split(with: other)
        browser.window.orderFront(nil)
        defer { browser.window.orderOut(nil) }
        await eventually("둘 다 열림") { mine.title == "안 눌림" && other.title == "안 눌림" && !mine.isLoading && !other.isLoading }
        try await Task.sleep(for: .milliseconds(300))
        let order = store.container.subviews
        press(at: other.webView.convert(CGPoint(x: other.webView.bounds.midX, y: other.webView.bounds.midY), to: nil))
        #expect(store.selected === other && store.beside === mine)
        // 시험용 창은 활성 창이 아니라 WebKit이 클릭을 버린다. 누르는 동안 웹뷰를 옮기지 않는지만 본다.
        #expect(store.container.subviews == order)
        press(at: mine.webView.convert(CGPoint(x: 20, y: 20), to: nil))
        #expect(store.selected === mine && store.beside === other)
    }

    @Test func 나눈_채_창을_좁혀도_화면이_창_밖으로_나가지_않는다() async throws {
        browser.window.orderFront(nil)
        defer { browser.window.orderOut(nil) }
        for width in [1280.0, 640] {
            browser.window.setContentSize(NSSize(width: width, height: 560))
            if store.beside == nil { browser.toggleSplit() }
            try await Task.sleep(for: .milliseconds(500))
        }
        let area = store.container.convert(store.container.bounds, to: nil)
        #expect(area.minX >= 0 && area.maxX <= 640, "\(area)")
        browser.toggleBookmarks()
        try await Task.sleep(for: .milliseconds(300))
        let left = store.container.convert(store.container.bounds, to: nil)
        #expect(left.minX >= 250 && left.maxX <= 640, "\(left)")
    }
}
