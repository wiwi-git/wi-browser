import AppKit
import Testing
import WebKit
import WiProtocol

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
        store.data.save()

        let next = TabStore(paths: paths)
        next.restore()
        #expect(next.tabs.map(\.label).contains("가") && next.tabs.count == 2 && next.selected?.isBlank == true)
        next.reopenClosed()
        #expect(next.selected?.title == "나" && next.selected?.group?.name == "일", "보던 탭이 먼저, 묶음째로 돌아온다")
        next.reopenClosed()
        #expect(next.selected?.title == "다")
        next.data.save()
        #expect(TabArchiveProbe.titles(paths).sorted() == ["가", "나", "다"], "되살린 탭까지 다시 저장한다")

        store.data.save()
        let early = TabStore(paths: paths)
        let opened = early.open(server.url("/a"), select: true)
        early.restore()
        #expect(early.selected === opened && early.tabs.count == 2, "먼저 연 탭은 그대로 두고 고정한 탭만 더한다")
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
        store.data.setZoom(1.5)
        #expect(tab.webView.pageZoom == 1.5 && ai.webView.pageZoom == 1)
        browser.zoomOut()
        #expect(tab.webView.pageZoom == 1.25)
        store.data.setZoom(2)
        #expect(tab.webView.pageZoom == 1.25, "따로 정한 사이트는 그대로다")
        browser.zoomReset()
        #expect(tab.webView.pageZoom == 2)
    }

    @Test func 다운로드_폴더를_바꾸고_없어지면_원래_폴더를_쓴다() async throws {
        let folder = paths.support + "/받은 것"
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let standard = store.downloads.folder
        store.preferences.set(\.downloadFolder, folder)
        let server = try await TestServer(["/f": ("Content-Type: text/plain\r\nContent-Disposition: attachment; filename=\"a.txt\"", "내용")])
        store.selected!.webView.load(URLRequest(url: server.url("/f")))
        await eventually("받음") { store.downloads.items.first?.state == .done }
        #expect(try String(contentsOfFile: folder + "/a.txt", encoding: .utf8) == "내용")
        try FileManager.default.removeItem(atPath: folder)
        #expect(store.downloads.folder == standard)
    }

    @Test func 기록을_끄면_남기지_않고_제안에서도_뺄_수_있다() async throws {
        let server = try await TestServer(["/a": (html, "<title>하나</title>"), "/b": (html, "<title>둘</title>")])
        let tab = store.selected!
        tab.webView.load(URLRequest(url: server.url("/a")))
        // 주소가 먼저, 제목이 나중에 기록된다.
        await eventually("기록됨") { store.history.visits.map(\.title) == ["하나"] }
        store.preferences.set(\.keepsHistory, false)
        tab.webView.load(URLRequest(url: server.url("/b")))
        await eventually("둘") { tab.title == "둘" && !tab.isLoading }
        try await Task.sleep(for: .milliseconds(200))
        #expect(store.history.visits.map(\.title) == ["하나"])
        browser.zoomIn()
        let zooms = try String(contentsOfFile: paths.siteZoom, encoding: .utf8)
        #expect(tab.webView.pageZoom == 1.1 && zooms == "{}", "처음 정한 사이트는 파일에 남기지 않는다")
        // 다시 켜도 끈 동안 본 페이지는 들어가지 않는다.
        store.preferences.set(\.keepsHistory, true)
        _ = try await tab.webView.evaluateJavaScript("document.title = '바뀜'; 1")
        await eventually("바뀜") { tab.title == "바뀜" }
        try await Task.sleep(for: .milliseconds(200))
        #expect(store.history.visits.map(\.title) == ["하나"])
        store.history.removeAll()
        #expect(store.hasTraces, "확대 기록만 있어도 지울 수 있다")
        store.data.clearHistory()
        #expect(!store.hasTraces)
        store.history.record(server.url("/a"), title: "하나")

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
        await store.data.clearSites(.personal)
        #expect(await cookies(mine) == 0)
        #expect(await cookies(ai) == 1)
    }

    @Test func 링크를_눌러_켜면_처음_연_빈_탭에_연다() async throws {
        let server = try await TestServer(["/": (html, "<title>링크</title>")])
        let first = TabStore(paths: paths)
        first.restore()
        let window = BrowserWindow(agents: Agents(store: first))
        defer { window.window.orderOut(nil) }
        window.openFromOtherApp([server.url("/")])
        #expect(first.tabs.count == 1)
        await eventually("열림") { first.selected?.title == "링크" }
        window.openFromOtherApp([server.url("/")])
        #expect(first.tabs.count == 2, "그다음부터는 새 탭이다")
    }

    @Test func 설정에서_기록을_열면_설정이_닫힌_뒤에_뜬다() async throws {
        browser.window.orderFront(nil)
        defer { browser.window.orderOut(nil) }
        browser.showSettings(.privacy)
        await eventually("설정") { browser.window.attachedSheet != nil }
        let settings = browser.window.attachedSheet
        browser.leaveSettings { browser.openHistory() }
        await eventually("기록") { browser.window.attachedSheet != nil && browser.window.attachedSheet !== settings }
        #expect(browser.showsHistory && !browser.showsSettings)
        browser.showsHistory = false
        await eventually("닫힘") { browser.window.attachedSheet == nil }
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

/// 저장된 탭의 제목.
private enum TabArchiveProbe {
    static func titles(_ paths: AppPaths) -> [String] {
        guard let data = FileManager.default.contents(atPath: paths.tabs), let saved = try? JSONDecoder().decode(SavedTabs.self, from: data) else { return [] }
        return saved.tabs.filter { $0.url != nil }.map(\.title)
    }
}
