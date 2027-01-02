import AppKit
import Foundation
import Testing
import WiProtocol

@testable import WiBrowser

@MainActor private func makePaths() -> AppPaths { AppPaths(testDirectory: NSTemporaryDirectory() + "wi-" + UUID().uuidString) }
private func page(_ text: String) -> URL { URL(string: text)! }

@MainActor @Test func 같은_주소는_한_줄로_모으고_최근_것을_앞에_둔다() {
    let history = History(paths: makePaths())
    history.record(page("https://a.com/"), title: "가")
    history.record(page("https://b.com/"), title: "나")
    history.record(page("https://a.com/"), title: "")
    #expect(history.visits.map(\.title) == ["가", "나"] && history.visits.map(\.count) == [2, 1])
    history.retitle(page("https://b.com/"), "새 제목")
    #expect(history.visits[1].title == "새 제목")
    for url in ["about:blank", "file:///etc/hosts", "data:text/html,x", "blob:https://a.com/1"] {
        history.record(page(url), title: "")
    }
    history.record(page("https://kim:secret@c.com/x"), title: "")
    #expect(history.visits.map(\.url.absoluteString) == ["https://c.com/x", "https://a.com/", "https://b.com/"])
}

@MainActor @Test func 오래된_기록부터_버린다() {
    let history = History(paths: makePaths())
    for number in 0...History.limit { history.record(page("https://a.com/\(number)"), title: "") }
    #expect(history.visits.count == History.limit && history.visits.last?.url.path() == "/1")
}

@MainActor @Test func 기록과_북마크를_본인만_읽게_저장하고_되살린다() throws {
    let paths = makePaths()
    let history = History(paths: paths), bookmarks = Bookmarks(paths: paths)
    history.record(page("https://a.com/"), title: "가")
    history.record(page("https://b.com/"), title: "나")
    history.save()
    bookmarks.toggle(page("https://a.com/"), title: "가")
    #expect(bookmarks.contains(page("https://a.com/")))
    for path in [paths.history, paths.bookmarks] {
        #expect(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int == 0o600)
    }
    #expect(History(paths: paths).visits.map(\.title) == ["나", "가"])
    #expect(Bookmarks(paths: paths).items.map(\.title) == ["가"])

    history.remove(page("https://b.com/"))
    #expect(History(paths: paths).visits.map(\.title) == ["가"])
    history.removeAll()
    bookmarks.toggle(page("https://a.com/"), title: "가")
    #expect(History(paths: paths).visits.isEmpty && Bookmarks(paths: paths).items.isEmpty)
}

@MainActor @Test func 읽을_수_없는_기록은_지우지_않고_옆에_둔다() throws {
    let paths = makePaths()
    try paths.prepare()
    try "깨진 파일".write(toFile: paths.history, atomically: true, encoding: .utf8)
    let history = History(paths: paths)
    history.record(page("https://a.com/"), title: "")
    history.save()
    let kept = try FileManager.default.contentsOfDirectory(atPath: paths.support).filter { $0.contains("history.json.broken") }
    try #require(kept.count == 1)
    #expect(try String(contentsOfFile: paths.support + "/" + kept[0], encoding: .utf8) == "깨진 파일")
    #expect(History(paths: paths).visits.count == 1)
}

@MainActor @Test func 도메인과_북마크와_자주_연_것을_먼저_제안한다() {
    let paths = makePaths()
    let history = History(paths: paths), bookmarks = Bookmarks(paths: paths)
    history.record(page("https://x.com/news"), title: "뉴스 자주")
    history.record(page("https://x.com/news"), title: "뉴스 자주")
    history.record(page("https://y.com/news"), title: "뉴스 한 번")
    history.record(page("https://www.news.com/"), title: "도메인")
    bookmarks.toggle(page("https://z.com/news"), title: "별")
    func titles(_ text: String) -> [String] { Suggestion.find(text, history: history, bookmarks: bookmarks).map(\.title) }
    #expect(titles("news") == ["도메인", "별", "뉴스 자주", "뉴스 한 번"])
    #expect(titles("뉴스 y.com") == ["뉴스 한 번"] && titles(" ").isEmpty && titles("없는말").isEmpty)
    bookmarks.toggle(page("https://y.com/news"), title: "뉴스 한 번")
    #expect(titles("y.com") == ["뉴스 한 번"], "북마크와 기록에 모두 있어도 한 번만")
    for number in 0..<10 { history.record(page("https://many.com/\(number)"), title: "") }
    #expect(titles("many").count == 6)
}

@MainActor @Test func 화살표로_제안을_고른다() {
    let suggestions = AddressSuggestions()
    #expect(!suggestions.move(1))
    suggestions.show(["a", "b"].map { Suggestion(url: page("https://\($0).com"), title: $0, isBookmark: false) })
    #expect(suggestions.choice == nil && suggestions.move(1) && suggestions.choice?.title == "a")
    #expect(suggestions.move(1) && suggestions.choice?.title == "b")
    #expect(suggestions.move(1) && suggestions.choice == nil, "끝을 지나면 쓴 글로 돌아간다")
    #expect(suggestions.move(-1) && suggestions.choice?.title == "b")
}

extension BrowserTests {
    @Test func 내가_연_페이지만_방문_기록에_남긴다() async throws {
        let server = try await TestServer([
            "/1": (html, "<title>하나</title>"), "/2": (html, "<title>둘</title>"), "/ai": (html, "<title>AI가 연 곳</title>"),
        ])
        let ai = agents.open(server.url("/ai"), for: Session(id: 1))
        await eventually("AI 탭") { ai.title == "AI가 연 곳" && !ai.isLoading }
        let tab = store.selected!
        for (path, title) in [("/1", "하나"), ("/2", "둘"), ("/1", "하나")] {
            browser.go(server.url(path).absoluteString)
            await eventually("\(title) 기록") { store.history.visits.first?.title == title }
        }
        #expect(store.history.visits.map(\.title) == ["하나", "둘"] && store.history.visits.map(\.count) == [2, 1])

        // 문서를 새로 열지 않고 주소를 바꾸는 사이트.
        _ = try await tab.webView.evaluateJavaScript("history.pushState({}, '', '/3'); document.title = '셋'; 1")
        await eventually("주소만 바뀐 페이지") { store.history.visits.first?.title == "셋" }
        #expect(store.history.visits.first?.url.path() == "/3")

        // 열지 못한 주소는 남기지 않는다.
        browser.go("http://127.0.0.1:59871/none")
        await eventually("열기 실패") { tab.loadError != nil }
        #expect(!store.history.visits.contains { $0.url.path() == "/none" })
        store.data.save()
        #expect(History(paths: paths).visits.count == 3)

        browser.toggleBookmark()
        #expect(store.bookmarks.items.isEmpty, "열지 못한 페이지는 북마크하지 않는다")
        store.select(ai)
        browser.openFromLibrary(server.url("/2"))
        #expect(store.selected !== ai && store.selected?.rules.belongsToUser == true)
        await eventually("새 탭에서 연다") { store.selected?.title == "둘" }
        browser.toggleBookmark()
        #expect(store.bookmarks.items.map(\.title) == ["둘"])
    }
}

extension BrowserTests {
    private func key(_ code: UInt16, _ characters: String) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            browser.window.sendEvent(NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: browser.window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!)
        }
    }

    @Test func 주소창에서_제안을_고르거나_쓴_대로_연다() async throws {
        let server = try await TestServer(["/one": (html, "<title>첫 글</title>"), "/two": (html, "<title>둘째 글</title>")])
        let tab = store.selected!
        for (path, title) in [("/one", "첫 글"), ("/two", "둘째 글")] {
            browser.go(server.url(path).absoluteString)
            await eventually("열기") { store.history.visits.first?.title == title }
        }
        let host = browser.window.contentView!
        host.layoutSubtreeIfNeeded()
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let field = try #require(all(host).compactMap { $0 as? NSTextField }.first { $0.isEditable })
        func type(_ text: String) async throws {
            browser.window.makeFirstResponder(nil)
            try await Task.sleep(for: .milliseconds(100))
            browser.window.makeFirstResponder(field)
            try await Task.sleep(for: .milliseconds(100))
            #expect(browser.suggestions.items.isEmpty, "앱이 채운 주소에는 제안하지 않는다")
            let editor = try #require(field.currentEditor() as? NSTextView)
            editor.selectAll(nil)
            editor.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        try await type("첫 글")
        await eventually("제안") { browser.suggestions.items.map(\.title) == ["첫 글"] }
        key(125, "\u{F701}")
        await eventually("아래 화살표로 고른다") { browser.suggestions.choice?.title == "첫 글" }
        key(36, "\r")
        await eventually("고른 것을 연다") { tab.title == "첫 글" && !tab.isLoading }
        await eventually("제안이 사라진다") { browser.suggestions.items.isEmpty }

        // 고르지 않으면 쓴 글을 그대로 연다.
        try await type(server.url("/two").absoluteString)
        await eventually("제안") { !browser.suggestions.items.isEmpty }
        #expect(browser.suggestions.choice == nil)
        key(36, "\r")
        await eventually("쓴 주소를 연다") { tab.title == "둘째 글" && !tab.isLoading }

        // Escape는 원래 주소로 되돌리고 제안을 닫는다.
        try await type("첫")
        await eventually("제안") { !browser.suggestions.items.isEmpty }
        key(53, "\u{1B}")
        await eventually("제안을 닫는다") { browser.suggestions.items.isEmpty && field.stringValue == server.url("/two").absoluteString }
        #expect(tab.title == "둘째 글")

        // 제안을 마우스로 누른다. 누르고 있는 동안 목록이 사라지면 안 된다.
        browser.window.orderFront(nil)
        defer { browser.window.orderOut(nil) }
        try await type("첫 글")
        await eventually("제안") { browser.suggestions.items.map(\.title) == ["첫 글"] }
        try await Task.sleep(for: .milliseconds(200))
        let area = tab.webView.convert(tab.webView.bounds, to: nil)
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.sendEvent(NSEvent.mouseEvent(
                with: kind, location: CGPoint(x: area.midX, y: area.maxY - 25), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: browser.window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 1)!)
            try await Task.sleep(for: .milliseconds(80))
        }
        await eventually("누른 것을 연다") { tab.title == "첫 글" && !tab.isLoading }
    }
}

@MainActor
@Test func 깨진_권한_파일은_덮어쓰지_않고_보관한다() throws {
    let folder = NSTemporaryDirectory() + "wi-" + UUID().uuidString
    let paths = AppPaths(testDirectory: folder)
    defer { try? FileManager.default.removeItem(atPath: folder) }
    try paths.prepare()
    try "{\"sites\": 깨짐".write(toFile: paths.permissions, atomically: true, encoding: .utf8)
    SitePermissions(paths: paths).set("example.com", .block)
    #expect(SitePermissions(paths: paths).level("a.example.com") == .block)
    let names = try FileManager.default.contentsOfDirectory(atPath: folder)
    #expect(names.contains { $0.hasPrefix("permissions.json.broken-") })
    let mode = try FileManager.default.attributesOfItem(atPath: paths.permissions)[.posixPermissions] as? Int
    #expect(mode == 0o600)
}
