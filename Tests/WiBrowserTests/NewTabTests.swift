import AppKit
import Foundation
import Testing
import WiProtocol

@testable import WiBrowser

/// 새 탭 화면과 새 탭 알림, 버튼 힌트.
extension BrowserTests {
    @Test func 새_탭은_첫_페이지가_도착할_때까지_새_탭_화면을_보인다() async throws {
        let server = try await TestServer(["/a": (html, "<title>가</title>")])
        let tab = store.selected!
        #expect(tab.isBlank)
        // 열지 못하면 빈 웹페이지가 드러나지 않고 오류 화면이 덮는다.
        browser.go("http://127.0.0.1:59999/")
        await eventually("오류") { tab.loadError != nil }
        browser.go(server.url("/a").absoluteString)
        await eventually("페이지") { tab.title == "가" }
        #expect(!tab.isBlank)
        // 저장했다 되살린 빈 탭도 새 탭이고, 페이지가 있던 탭은 아니다.
        browser.newTab()
        await eventually("검색칸에 커서") { browser.window.firstResponder is NSTextView }
        store.data.save()
        let next = TabStore(paths: paths)
        next.restore()
        #expect(next.tabs.map(\.isBlank) == [false, true])
        #expect(next.justOpened == nil)
    }

    @Test func 새_탭이_열리면_알리고_뒤에_열린_탭은_볼_때까지_표시한다() async throws {
        #expect(store.justOpened == nil)
        browser.newTab()
        let front = store.selected!
        #expect(store.justOpened === front && !front.isUnseen)
        let behind = store.open(nil, select: false)
        #expect(store.justOpened === behind && behind.isUnseen)
        store.select(behind)
        #expect(!behind.isUnseen)
        store.close(behind)
        #expect(store.justOpened == nil)
        // AI의 탭은 알리지 않는다.
        let ai = agents.open(nil, for: Session(id: 1))
        #expect(store.justOpened == nil && !ai.isUnseen)
    }

    @Test func 힌트는_잠깐_머물러야_뜨고_옆_버튼으로_바로_옮겨_간다() async throws {
        let hints = Hints(), first = UUID(), second = UUID()
        func hint(_ id: UUID, _ text: String) -> Hints.Hint { .init(owner: id, text: text, anchor: .zero) }
        hints.enter(hint(first, "가"))
        hints.leave(first)
        try await Task.sleep(for: .seconds(0.6))
        #expect(hints.shown == nil)
        hints.enter(hint(first, "가"))
        await eventually("힌트") { hints.shown?.text == "가" }
        // 옆 버튼에 들어간 뒤에 온, 앞 버튼에서 나왔다는 알림은 새 힌트를 지우지 않는다.
        hints.enter(hint(second, "나"))
        hints.leave(first)
        #expect(hints.shown?.text == "나")
        hints.leave(second)
        #expect(hints.shown == nil)
    }
}
