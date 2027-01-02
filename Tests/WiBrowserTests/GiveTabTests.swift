import Foundation
import Testing
import WebKit
import WiProtocol

@testable import WiBrowser

/// 사용자의 탭을 AI에게 넘기고 되찾기.
extension BrowserTests {
    /// 로그인한 내 탭을 연다.
    private func signedIn(_ extra: [String: String] = [:]) async throws -> (TestServer, Tab) {
        var pages = [
            "/set": (headers: html + "\r\nSet-Cookie: login=personal; Path=/", body: "<title>설정</title>"),
            "/get": (headers: html, body: "<title>{{cookie}}</title><button onclick=\"this.textContent = '눌림'\">확인</button>"),
        ]
        for (path, body) in extra { pages[path] = (html, body) }
        let server = try await TestServer(pages), mine = store.selected!
        browser.window.contentView?.layoutSubtreeIfNeeded()
        mine.webView.load(URLRequest(url: server.url("/set")))
        await eventually("설정") { mine.title == "설정" && !mine.isLoading }
        mine.webView.load(URLRequest(url: server.url("/get")))
        await eventually("로그인") { mine.title.contains("login=personal") && !mine.isLoading }
        return (server, mine)
    }
    private func hasScript(_ tab: Tab) async -> Bool {
        (try? await tab.webView.callAsyncJavaScript("return typeof globalThis.__wi", in: nil, contentWorld: PageWorld.shared)) as? String != "undefined"
    }

    @Test func 내_탭을_넘기면_AI가_로그인된_채로_이어받고_되찾을_수_있다() async throws {
        let (server, mine) = try await signedIn(), session = trusted(7), router = ToolRouter(agents: agents)
        defer { withExtendedLifetime(server) {} }
        agents.join(session)
        #expect(await call(router, session, "snapshot").text.contains("no_tab"), "넘기기 전에는 볼 수 없다")
        let given = try #require(agents.give(mine, to: session))
        #expect(store.selected === given && store.tabs.count == 1 && given.owner === session)
        await eventually("같은 페이지") { given.title.contains("login=personal") && !given.isLoading }
        let page = await call(router, session, "snapshot").text
        #expect(page.hasPrefix("! 사용자가 탭 \(given.id)") && page.contains("확인"), "\(page)")
        let clicked = await call(router, session, "click", ["ref": try ref(page, "확인")]).text
        #expect(clicked.contains("눌림"), "\(clicked)")
        #expect(await call(router, session, "tabs", ["action": "list"]).text.contains("(사용자가 넘겨줌)"))

        let back = agents.takeBack(given)
        #expect(store.selected === back && store.tabs.count == 1 && back.owner == nil && back.rules.belongsToUser)
        #expect(session.currentTab == nil)
        await eventually("내 페이지") { back.title.contains("login=personal") && back.canGoBack }
        #expect(await !hasScript(back), "되찾은 탭에는 읽기 스크립트가 없다")
        let after = await call(router, session, "snapshot").text
        #expect(after.contains("사용자에게 돌아갔습니다") && after.contains("no_tab"), "\(after)")
        #expect(await call(router, session, "snapshot", ["tab": back.id]).text.contains("no_tab"))
    }

    @Test func 넘겨받은_탭에서는_다른_사이트로_나가지_못한다() async throws {
        let (server, mine) = try await signedIn(), session = trusted(7), router = ToolRouter(agents: agents)
        agents.join(session)
        let given = try #require(agents.give(mine, to: session)), port = server.listener.port!.rawValue
        await eventually("같은 페이지") { given.title.contains("personal") && !given.isLoading }
        let other = "http://localhost:\(port)/get"
        #expect(await call(router, session, "navigate", ["url": other]).text.contains("other_site"))
        #expect(given.url == server.url("/get"))
        // 페이지가 스스로 옮기거나 창을 띄워도 같다.
        _ = try await given.webView.evaluateJavaScript("location.href = '\(other)'; 0")
        await eventually("막았다고 알린다") { given.ai?.notices.contains { $0.contains("밖으로 나가지") } == true }
        _ = try await given.webView.evaluateJavaScript("window.open('\(other)'); 0")
        await eventually("창이 뜬다") { store.tabs.count == 2 }
        let popup = store.tabs[1]
        await eventually("창에서도 막는다") { popup.ai?.notices.isEmpty == false }
        #expect(popup.isGiven && popup.owner === session && popup.url?.host() != "localhost")
        // 같은 사이트 안은 갈 수 있고, 새 탭은 AI 프로필이라 내 로그인이 없다.
        #expect(await call(router, session, "navigate", ["url": server.url("/set").absoluteString, "tab": given.id]).isError == false)
        let fresh = await call(router, session, "navigate", ["url": server.url("/get").absoluteString, "new_tab": true]).text
        #expect(fresh.contains("cookie: 없음"), "\(fresh)")
    }

    @Test func 넘긴_탭은_AI가_닫거나_떠나도_사용자에게_돌아온다() async throws {
        let (server, mine) = try await signedIn(), session = trusted(7), router = ToolRouter(agents: agents)
        defer { withExtendedLifetime(server) {} }
        agents.join(session)
        let given = try #require(agents.give(mine, to: session))
        await eventually("같은 페이지") { given.title.contains("personal") && !given.isLoading }
        store.data.save()
        #expect(try String(contentsOfFile: paths.tabs, encoding: .utf8).contains("get"), "넘긴 탭도 내 탭으로 저장한다")
        _ = await call(router, session, "tabs", ["action": "close"])
        #expect(store.tabs.count == 1 && store.selected?.rules.belongsToUser == true)
        let again = store.selected!
        await eventually("다시 열림") { again.title.contains("personal") && !again.isLoading }
        _ = try #require(agents.give(again, to: session))
        agents.leave(session)
        #expect(store.tabs.count == 1 && store.selected?.rules.belongsToUser == true && agents.sessions.isEmpty)
        #expect(agents.give(store.selected!, to: session) == nil, "떠난 AI에게는 넘기지 못한다")
    }

    @Test func 허락해야_넘기고_주소를_치면_되찾는다() async throws {
        let (server, mine) = try await signedIn(["/next": "<title>다음</title>"]), session = trusted(7)
        agents.join(session)
        var asked = ""
        browser.confirm = { title, info, _ in asked = title + info; return false }
        await browser.give(mine, to: session)
        #expect(asked.contains("127.0.0.1") && mine.owner == nil && store.tabs[0] === mine)
        browser.confirm = { _, _, _ in true }
        await browser.give(mine, to: session)
        #expect(store.selected?.isGiven == true)
        browser.go(server.url("/next").absoluteString)
        #expect(store.selected?.rules.belongsToUser == true)
        await eventually("내 탭에서 열린다") { store.selected?.title == "다음" }
        // 새 탭과 AI의 탭은 넘길 수 없다.
        #expect(!agents.canGive(store.open(nil, select: false)) && !agents.canGive(agents.open(server.url("/get"), for: session)))
    }
}
