import AppKit
import Testing

@testable import WiBrowser

/// 상단 바를 두 번 누르기.
extension BrowserTests {
    private func titleAreas(in view: NSView) -> [TitleAreaView] {
        (view as? TitleAreaView).map { [$0] } ?? view.subviews.flatMap(titleAreas)
    }

    /// 창의 왼쪽 위에서 잰 자리를 두 번 누른다.
    private func doubleClick(_ x: Double, _ down: Double) async throws {
        let window = browser.window, point = NSPoint(x: x, y: window.contentView!.bounds.height - down)
        for (type, count) in [(NSEvent.EventType.leftMouseDown, 1), (.leftMouseUp, 1), (.leftMouseDown, 2), (.leftMouseUp, 2)] {
            NSApp.sendEvent(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: count, pressure: 1)!)
            try await Task.sleep(for: .milliseconds(30))
        }
        // 창이 커지는 움직임이 끝날 때까지 기다린다.
        try await Task.sleep(for: .milliseconds(500))
    }

    @Test func 상단_바의_빈_곳을_두_번_누르면_창이_커지고_다시_누르면_돌아온다() async throws {
        let window = browser.window, content = try #require(window.contentView)
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        window.setFrame(NSRect(x: 100, y: 100, width: 900, height: 600), display: true)
        content.layoutSubtreeIfNeeded()
        let areas = titleAreas(in: content), before = window.frame
        #expect(areas.count == 2)
        // 이 맥의 설정과 상관없이 확인한다.
        for area in areas { area.doubleClickAction = { nil } }
        // 사이드바 위, 도구 막대에서 제목 막대에 걸치는 높이와 그 아래.
        for (x, down) in [(150.0, 18.0), (237, 6), (237, 40)] {
            try await doubleClick(x, down)
            #expect(window.frame.width > before.width && window.frame.height > before.height, "\(x) \(down) \(window.frame)")
            try await doubleClick(x, down)
            #expect(window.frame == before, "\(x) \(down)")
        }
        // 주소창과 페이지에서는 커지지 않는다.
        for down in [22.0, 400] {
            let hit = content.superview?.hitTest(NSPoint(x: 450, y: content.bounds.height - down))
            #expect(hit != nil && !(hit is TitleAreaView), "\(String(describing: hit))")
        }
        // 맥에서 "아무것도 하지 않음"을 골랐으면 따른다.
        for area in areas { area.doubleClickAction = { "None" } }
        try await doubleClick(237, 40)
        #expect(window.frame == before)
    }
}
