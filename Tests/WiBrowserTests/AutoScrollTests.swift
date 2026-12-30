import AppKit
import Testing
import WebKit

@testable import WiBrowser

extension BrowserTests {
    @Test func 휠_버튼을_누르고_마우스를_옮기면_페이지가_움직인다() async throws {
        let server = try await TestServer([
            "/": (html, "<title>가</title><body style='margin:0;height:9000px'><a href='/b' style='display:block;height:100px'>링크</a>"), "/b": (html, "<title>나</title>"),
        ])
        let tab = store.selected!, scroll = browser.autoScroll
        tab.webView.load(URLRequest(url: server.url("/")))
        browser.window.contentView?.layoutSubtreeIfNeeded()
        browser.window.orderFront(nil)
        defer { browser.window.orderOut(nil) }
        await eventually("가") { tab.title == "가" && !tab.isLoading }
        var pointer = NSPoint(x: 500, y: 500)
        scroll.pointer = { pointer }
        /// 페이지의 위에서 `y`만큼 내려온 곳에 보낸다.
        func send(_ type: NSEvent.EventType, y: Double) throws {
            let view = tab.webView, place = view.convert(NSPoint(x: 200, y: view.isFlipped ? y : view.bounds.height - y), to: nil)
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: browser.window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            guard type == .otherMouseDown || type == .otherMouseUp else { return NSApp.sendEvent(event) }
            let button = try #require(event.cgEvent)
            button.setIntegerValueField(.mouseEventButtonNumber, value: 2)
            let middle = try #require(NSEvent(cgEvent: button))
            try #require(middle.buttonNumber == 2 && middle.window === browser.window && abs(middle.locationInWindow.y - place.y) < 1)
            NSApp.sendEvent(middle)
        }
        func top() async -> Double { (try? await tab.webView.evaluateJavaScript("scrollY") as? Double) ?? -1 }
        func moves(_ isRight: (Double) -> Bool) async throws -> Bool {
            for _ in 0..<50 {
                if isRight(await top()) { return true }
                try await Task.sleep(for: .milliseconds(100))
            }
            return false
        }

        try send(.otherMouseDown, y: 300)
        try send(.otherMouseUp, y: 300)
        await eventually("켜짐") { scroll.isOn }
        #expect(await top() == 0, "옮기기 전에는 가만히 있는다")
        pointer.y -= 150
        #expect(try await moves { $0 > 300 }, "아래로 옮기면 내려간다")
        pointer.y += 350
        let low = await top()
        #expect(try await moves { $0 < low - 100 }, "위로 옮기면 올라간다")
        // 아무 데나 누르면 끝난다.
        try send(.leftMouseDown, y: 300)
        try send(.leftMouseUp, y: 300)
        #expect(!scroll.isOn)

        // 누른 채 옮겼으면 놓을 때 끝난다.
        pointer = NSPoint(x: 500, y: 500)
        try send(.otherMouseDown, y: 300)
        await eventually("다시 켜짐") { scroll.isOn }
        pointer.y -= 100
        try send(.otherMouseUp, y: 300)
        #expect(!scroll.isOn)

        // 켜지기 전에 끌었다가 놓으면 켜지지 않는다.
        pointer = NSPoint(x: 500, y: 500)
        try send(.otherMouseDown, y: 300)
        pointer.y -= 100
        try send(.otherMouseUp, y: 300)
        try await Task.sleep(for: .milliseconds(400))
        #expect(!scroll.isOn)

        // AI가 탭을 열어도 이어지고, 다른 앱으로 가면 끝난다.
        func start() async throws {
            pointer = NSPoint(x: 500, y: 500)
            try send(.otherMouseDown, y: 300)
            try send(.otherMouseUp, y: 300)
            await eventually("켜짐") { scroll.isOn }
        }
        try await start()
        let session = trusted(7)
        agents.join(session)
        store.close(agents.open(server.url("/b"), for: session))
        try await Task.sleep(for: .milliseconds(200))
        #expect(scroll.isOn)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: browser.window)
        #expect(!scroll.isOn)

        // 글자를 쳐도 끝나고, 그 글자는 페이지로 간다. Esc만 삼킨다.
        for (code, isEaten) in [(UInt16(53), true), (0, false)] {
            try await start()
            let key = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: browser.window.windowNumber, context: nil,
                characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: code))
            #expect(scroll.handle(key, over: nil) { true } == isEaten && !scroll.isOn)
        }

        // 스크롤하는 곳이 창 전체가 아닌 페이지와, 움직일 수 없는 페이지.
        for (style, works) in [
            ("html{height:100%;overflow:hidden}body{height:100%;overflow:auto}", true), ("html{overflow:hidden}", false), ("body{overflow:hidden}", false),
            ("body{cursor:grab}", false), ("", true),
        ] {
            _ = try await tab.webView.callAsyncJavaScript("""
                document.getElementById('t')?.remove();
                document.head.insertAdjacentHTML('beforeend', '<style id=t>' + style + '</style>');
                document.body.style.height = style.startsWith('html{height') ? '' : '9000px';
                if (!document.getElementById('long')) document.body.insertAdjacentHTML('beforeend', '<div id=long style="height:9000px"></div>');
                """, arguments: ["style": style], contentWorld: .page)
            pointer = NSPoint(x: 500, y: 500)
            try send(.otherMouseDown, y: 300)
            try send(.otherMouseUp, y: 300)
            try await Task.sleep(for: .milliseconds(300))
            #expect(scroll.isOn == works, "\(style)")
            scroll.cancel()
        }

        // 링크는 새 탭으로 연다.
        _ = try await tab.webView.evaluateJavaScript("scrollTo(0, 0); 0")
        try await Task.sleep(for: .milliseconds(300))
        try send(.otherMouseDown, y: 50)
        try send(.otherMouseUp, y: 50)
        await eventually("새 탭") { store.tabs.count == 2 }
        #expect(!scroll.isOn && tab.title == "가" && store.selected === tab, "보던 탭은 그대로")
    }
}
