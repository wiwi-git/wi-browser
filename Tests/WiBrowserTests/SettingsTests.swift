import AppKit
import Testing
import WebKit

@testable import WiBrowser

/// 설정 창에서 바꾸는 값과, 그 값이 쓰이는 곳.
extension BrowserTests {
    @Test func 검색_엔진을_바꾸면_주소창의_말을_그곳에서_찾는다() {
        #expect(SearchEngine.naver.url(for: "c++ 책")?.absoluteString == "https://search.naver.com/search.naver?query=c%2B%2B%20%EC%B1%85")
        for engine in SearchEngine.allCases {
            let url = AddressInput.url(from: "날씨 & 우산", search: engine)!
            #expect(url.scheme == "https" && URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map(\.value) == ["날씨 & 우산"], "\(engine)")
        }
        #expect(AddressInput.url(from: "naver.com", search: .daum)?.host() == "naver.com", "주소는 검색하지 않는다")
    }

    @Test func 설정은_저장되고_모르는_값이_있어도_나머지는_지킨다() throws {
        store.preferences.set(\.search, .naver)
        store.preferences.set(\.zoom, 1.25)
        #expect(Preferences(paths: paths).values == store.preferences.values && !store.preferences.isUnsaved)
        try #"{"search":"없는곳","zoom":99,"keepsHistory":false,"나중":1}"#.write(toFile: paths.preferences, atomically: true, encoding: .utf8)
        #expect(Preferences(paths: paths).values == { var it = Preferences.Values(); it.keepsHistory = false; return it }())
        try FileManager.default.removeItem(atPath: paths.preferences)
        try FileManager.default.createDirectory(atPath: paths.preferences + "/x", withIntermediateDirectories: true)
        store.preferences.set(\.search, .bing)
        #expect(store.preferences.isUnsaved && store.preferences.values.search == .bing, "저장하지 못해도 지금은 쓰고 알린다")
    }

    @Test func 새_탭으로_시작하면_고정한_탭만_남고_나머지는_다시_열_수_있다() async throws {
        let server = try await TestServer(["/a": (html, "<title>가</title>"), "/b": (html, "<title>나</title>"), "/c": (html, "<title>다</title>")])
        for (path, title) in [("/a", "가"), ("/b", "나"), ("/c", "다")] {
            let tab = store.open(server.url(path), select: path == "/b")
            await eventually("\(title)") { tab.title == title && !tab.isLoading }
        }
        let tabs = store.tabs
        store.pin(tabs.first { $0.title == "가" }!, true)
        store.group(tabs.first { $0.title == "나" }!, named: "일")
        store.preferences.set(\.startsFresh, true)
        store.save()

        let next = TabStore(paths: paths)
        next.restore()
        #expect(next.tabs.map(\.label).contains("가") && next.tabs.count == 2 && next.selected?.isBlank == true)
        next.reopenClosed()
        #expect(next.selected?.title == "나" && next.selected?.group?.name == "일", "보던 탭이 먼저, 묶음째로 돌아온다")
        next.reopenClosed()
        #expect(next.selected?.title == "다")
        store.preferences.set(\.startsFresh, false)
        let usual = TabStore(paths: paths)
        usual.restore()
        #expect(usual.tabs.count == store.tabs.count && usual.selected?.title == "나")
    }

    @Test func 기본_확대는_따로_정하지_않은_사이트와_내_탭에만_쓰인다() async throws {
        let server = try await TestServer(["/": (html, "<title>가</title>")])
        let tab = store.selected!
        let ai = store.open(server.url("/"), profile: .ai, rules: AITabRules(session: Session(id: 1), agents: agents), select: false)
        tab.webView.load(URLRequest(url: server.url("/")))
        await eventually("열림") { tab.title == "가" && ai.title == "가" }
        store.setZoom(1.5)
        #expect(tab.webView.pageZoom == 1.5 && ai.webView.pageZoom == 1)
        browser.zoomOut()
        #expect(tab.webView.pageZoom == 1.25)
        store.setZoom(2)
        #expect(tab.webView.pageZoom == 1.25, "따로 정한 사이트는 그대로다")
        browser.zoomReset()
        #expect(tab.webView.pageZoom == 2)
    }

    @Test func 다운로드_폴더를_바꾸고_없어지면_원래_폴더를_쓴다() throws {
        let folder = paths.support + "/받은 것"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let standard = store.downloads.folder
        store.preferences.set(\.downloadFolder, folder)
        #expect(store.downloads.folder.path(percentEncoded: false).precomposedStringWithCanonicalMapping.contains("받은 것"))
        try FileManager.default.removeItem(atPath: folder)
        #expect(store.downloads.folder == standard)
    }

    @Test func 기록을_끄면_남기지_않고_제안에서도_뺄_수_있다() async throws {
        let server = try await TestServer(["/a": (html, "<title>하나</title>"), "/b": (html, "<title>둘</title>")])
        let tab = store.selected!
        tab.webView.load(URLRequest(url: server.url("/a")))
        await eventually("기록됨") { store.history.visits.count == 1 }
        store.preferences.set(\.keepsHistory, false)
        tab.webView.load(URLRequest(url: server.url("/b")))
        await eventually("둘") { tab.title == "둘" && !tab.isLoading }
        try await Task.sleep(for: .milliseconds(200))
        #expect(store.history.visits.map(\.title) == ["하나"])

        store.bookmarks.toggle(URL(string: "https://one.example/")!, title: "하나 북마크")
        func found() -> [String] { Suggestion.find("하나", history: store.history, bookmarks: store.bookmarks, uses: store.preferences.values).map(\.title) }
        #expect(found().count == 2)
        store.preferences.set(\.suggestsHistory, false)
        #expect(found() == ["하나 북마크"])
        store.preferences.set(\.suggestsBookmarks, false)
        #expect(found().isEmpty)
    }

    @Test func 쿠키를_지우면_내_탭과_AI_탭을_따로_지운다() async throws {
        let server = try await TestServer(["/": (html, "<title>가</title>")])
        let mine = store.selected!, ai = store.open(server.url("/"), profile: .ai, select: false)
        mine.webView.load(URLRequest(url: server.url("/")))
        await eventually("열림") { mine.title == "가" && ai.title == "가" }
        for tab in [mine, ai] { _ = try await tab.webView.evaluateJavaScript("document.cookie = 'a=1; max-age=999'; 1") }
        func cookies(_ tab: Tab) async -> Int { await tab.webView.configuration.websiteDataStore.httpCookieStore.allCookies().count }
        for _ in 0..<50 where await cookies(mine) + cookies(ai) < 2 { try await Task.sleep(for: .milliseconds(100)) }
        #expect(await cookies(mine) == 1)
        await store.clearSites(.personal)
        #expect(await cookies(mine) == 0)
        #expect(await cookies(ai) == 1)
    }

    @Test func 설정_창은_모든_갈래를_담고_밝기를_바로_바꾼다() {
        #expect(SettingsPage.groups.flatMap(\.pages) == SettingsPage.allCases)
        browser.openConnections()
        #expect(browser.showsSettings && browser.settingsPage == .connections)
        browser.openExtensions()
        #expect(browser.settingsPage == .extensions)
        var next = false
        browser.leaveSettings { next = true }
        #expect(!browser.showsSettings && !next)
        browser.didLeaveSettings()
        #expect(next)
        defer { NSApp.appearance = nil }
        browser.setAppearance(.dark)
        #expect(browser.window.effectiveAppearance.name == .darkAqua)
        browser.setAppearance(.system)
        #expect(NSApp.appearance == nil)

        let groups = MainMenu.shortcuts(in: MainMenu.make(browser))
        #expect(groups.first?.menu == "wi browser" && groups.first?.items.first.map { $0.title + $0.keys } == "설정…⌘,")
        #expect(groups.flatMap(\.items).contains { $0.keys == "⇧⌘T" })
    }
}
