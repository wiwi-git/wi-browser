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

        // 링크는 새 탭으로 연다.
        _ = try await tab.webView.evaluateJavaScript("scrollTo(0, 0); 0")
        try await Task.sleep(for: .milliseconds(300))
        try send(.otherMouseDown, y: 50)
        try send(.otherMouseUp, y: 50)
        await eventually("새 탭") { store.tabs.count == 2 }
        #expect(!scroll.isOn && tab.title == "가")
    }
}
