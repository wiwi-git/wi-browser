import AppKit
import Testing

@testable import WiBrowser

extension BrowserTests {
    /// 창에 보낼 마우스 입력. 왼쪽과 오른쪽이 아닌 버튼의 번호는 `CGEvent`로만 적을 수 있다.
    /// 그렇게 바꾸면 드물게 창이나 자리가 어긋나므로, 맞는 것이 나올 때까지 다시 만든다.
    func mouse(_ type: NSEvent.EventType, button: Int64 = 0, at place: NSPoint) throws -> NSEvent {
        for _ in 0..<20 {
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: browser.window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            guard button > 1 else { return event }
            let raw = try #require(event.cgEvent)
            raw.setIntegerValueField(.mouseEventButtonNumber, value: button)
            if let made = NSEvent(cgEvent: raw), made.buttonNumber == Int(button), made.window === browser.window, abs(made.locationInWindow.y - place.y) < 1 {
                return made
            }
            RunLoop.main.run(until: .now + 0.05)
        }
        throw CocoaError(.featureUnsupported)
    }

    @Test func 마우스의_뒤로와_앞으로_버튼으로_페이지를_오간다() async throws {
        // 페이지가 버튼을 막아도 간다.
        let body = "<body style='height:900px'><script>for (const t of ['mousedown','mouseup','auxclick']) addEventListener(t, e => e.preventDefault())</script>"
        let server = try await TestServer(["/a": (html, "<title>가</title>" + body), "/b": (html, "<title>나</title>" + body), "/c": (html, "<title>다</title>" + body)])
        let tab = store.selected!, web = tab.webView
        browser.window.contentView?.layoutSubtreeIfNeeded()
        browser.window.orderFront(nil)
        defer { browser.window.orderOut(nil) }
        for (path, title) in [("/a", "가"), ("/b", "나"), ("/c", "다")] {
            web.load(URLRequest(url: server.url(path)))
            await eventually("\(title) 열림") { tab.title == title && !tab.isLoading }
        }
        func press(_ button: Int64) throws {
            for type in [NSEvent.EventType.otherMouseDown, .otherMouseUp] {
                NSApp.sendEvent(try mouse(type, button: button, at: web.convert(NSPoint(x: 200, y: 300), to: nil)))
            }
        }
        try press(3)
        await eventually("한 번에 한 쪽씩 뒤로") { tab.title == "나" && !tab.isLoading }
        try await Task.sleep(for: .milliseconds(300))
        #expect(tab.title == "나" && web.canGoBack && web.canGoForward)
        try press(4)
        await eventually("앞으로") { tab.title == "다" }
    }

    @Test func 나눈_화면에서는_뒤로_버튼을_누른_쪽이_움직인다() async throws {
        let server = try await TestServer(["/a": (html, "<title>가</title>"), "/b": (html, "<title>나</title>")])
        browser.window.setContentSize(NSSize(width: 1200, height: 600))
        browser.window.orderFront(nil)
        defer { browser.window.orderOut(nil) }
        let mine = store.selected!, other = store.open(nil, select: false)
        for tab in [mine, other] {
            for (path, title) in [("/a", "가"), ("/b", "나")] {
                tab.webView.load(URLRequest(url: server.url(path)))
                await eventually("\(title) 열림") { tab.title == title && !tab.isLoading }
            }
        }
        browser.showBeside(other)
        browser.window.contentView?.layoutSubtreeIfNeeded()
        // 옆쪽을 오류 화면이 덮고 있다.
        other.webView.load(URLRequest(url: URL(string: "http://127.0.0.1:59871/none")!))
        await eventually("오류") { other.loadError != nil }
        try #require(store.selected === mine && store.beside === other)
        func press(on tab: Tab) throws {
            let web = tab.webView, place = web.convert(NSPoint(x: web.bounds.midX, y: web.bounds.midY), to: nil)
            for type in [NSEvent.EventType.otherMouseDown, .otherMouseUp] { NSApp.sendEvent(try mouse(type, button: 3, at: place)) }
        }
        try press(on: other)
        #expect(store.selected === other, "덮은 화면 위에서도 그쪽을 고른다")
        await eventually("옆쪽이 뒤로") { other.title == "가" && other.loadError == nil }
        #expect(mine.title == "나", "반대쪽은 그대로다")
        try press(on: mine)
        await eventually("이쪽이 뒤로") { store.selected === mine && mine.title == "가" }
    }
}
