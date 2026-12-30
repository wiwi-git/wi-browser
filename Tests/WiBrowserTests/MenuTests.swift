import AppKit
import Testing

@testable import WiBrowser

extension BrowserTests {
    @Test func 기본_브라우저는_한_번만_묻고_안내는_닫으면_사라진다() async throws {
        let name = "wi-test-" + UUID().uuidString, defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var opened: Set<String> = [], asked: [String] = [], allows = false, isTogether = true
        func make(_ isSupported: Bool = true) -> DefaultBrowser {
            DefaultBrowser(isSupported: isSupported, defaults: defaults, opens: { opened.contains($0) }) {
                asked.append($0)
                guard allows else { throw CocoaError(.userCancelled) }
                opened.formUnion(isTogether ? ["http", "https"] : [$0])
            }
        }
        let state = make()
        browser.defaultBrowser = state
        #expect(state.showsHint && !make(false).showsHint)
        #expect(await state.become() == .refused && asked == ["http"], "거절하면 또 묻지 않는다")
        #expect(state.showsHint)
        allows = true
        browser.becomeDefault()
        await eventually("알린다") { browser.notice?.text.contains("정했습니다") == true }
        #expect(state.isDefault && asked == ["http", "http"], "한 번에 둘 다 바뀐다")
        browser.becomeDefault()
        #expect(browser.notice?.text.contains("이미") == true && asked.count == 2)
        browser.defaultBrowser = DefaultBrowser(isSupported: false, defaults: defaults, opens: { _ in false }, change: { asked.append($0) })
        browser.becomeDefault()
        #expect(browser.notice?.text.contains("개발용") == true && asked.count == 2)
        #expect(!state.showsHint)
        (opened, asked, isTogether) = ([], [], false)
        #expect(await state.become() == .done && asked == ["http", "https"], "https가 남았으면 마저 바꾼다")
        opened = []
        state.refresh()
        #expect(state.showsHint)
        state.hideHint()
        #expect(!state.showsHint && !make().showsHint, "다시 켜도 보이지 않는다")
    }

    @Test func 북마크는_단축키로_열리고_단축키는_겹치지_않는다() throws {
        let items = MainMenu.make(browser).items.flatMap { $0.submenu?.items ?? [] }.filter { !$0.keyEquivalent.isEmpty }
        let keys = items.map { "\($0.keyEquivalentModifierMask.rawValue) \($0.keyEquivalent)" }
        #expect(Set(keys).count == keys.count)
        let item = try #require(items.first { $0.keyEquivalent == "b" && $0.keyEquivalentModifierMask == [.command, .option] })
        NSApp.sendAction(try #require(item.action), to: item.target, from: item)
        #expect(browser.library == .bookmarks)
    }
}
