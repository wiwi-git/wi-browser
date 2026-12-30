import AppKit
import Testing

@testable import WiBrowser

extension BrowserTests {
    @Test func 북마크는_단축키로_열리고_단축키는_겹치지_않는다() throws {
        let items = MainMenu.make(browser).items.flatMap { $0.submenu?.items ?? [] }.filter { !$0.keyEquivalent.isEmpty }
        let keys = items.map { "\($0.keyEquivalentModifierMask.rawValue) \($0.keyEquivalent)" }
        #expect(Set(keys).count == keys.count)
        let item = try #require(items.first { $0.keyEquivalent == "b" && $0.keyEquivalentModifierMask == [.command, .option] })
        NSApp.sendAction(try #require(item.action), to: item.target, from: item)
        #expect(browser.library == .bookmarks)
    }
}
