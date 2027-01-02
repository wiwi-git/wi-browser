import AppKit
import Foundation
import Network
import Synchronization
import Testing
import WebKit

@testable import WiBrowser

/// 보낸 양식의 수를 센다.
private final class FormServer: Sendable {
    let posts = Mutex(0)
    let listener: NWListener
    var count: Int { posts.withLock { $0 } }

    init() async throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                let isForm = String(decoding: data ?? Data(), as: UTF8.self).hasPrefix("POST")
                if isForm { self?.posts.withLock { $0 += 1 } }
                let body = isForm ? "<title>완료</title>" : "<title>양식</title><form method=post action='/order'><input name=a value=1></form>"
                let head = "HTTP/1.1 200 OK\r\n\(html)\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data((head + body).utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listener.start(queue: .global())
        while listener.port == nil || listener.port == .any { try await Task.sleep(for: .milliseconds(10)) }
    }
    var url: URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)/")! }
    deinit { listener.cancel() }
}

/// 탭을 넘기고 되찾고 닫는 사이에 생기던 문제들.
extension BrowserTests {
    private func lend(_ server: TestServer, _ path: String = "/", to session: Session) async throws -> Tab {
        let mine = store.selected!
        mine.webView.load(URLRequest(url: server.url(path)))
        await eventually("열림") { !mine.title.isEmpty && !mine.isLoading }
        agents.join(session)
        let given = try #require(agents.give(mine, to: session)), title = mine.title
        await eventually("넘김") { given.title == title && !given.isLoading && given.url != nil }
        return given
    }
    private func key(_ text: String) {
        NSApp.sendEvent(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: browser.window.windowNumber, context: nil,
            characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: 0)!)
    }

    @Test func 탭을_되살릴_때_보낸_양식을_다시_보내지_않는다() async throws {
        let server = try await FormServer(), mine = store.selected!, session = trusted(7)
        agents.join(session)
        mine.webView.load(URLRequest(url: server.url))
        await eventually("양식") { mine.title == "양식" && !mine.isLoading }
        _ = try await mine.webView.evaluateJavaScript("document.forms[0].submit(); 0")
        await eventually("완료") { mine.title == "완료" && !mine.isLoading && mine.isFormResult }
        let given = try #require(agents.give(mine, to: session))
        await eventually("넘겨도") { given.loadError != nil }
        let back = agents.takeBack(given)
        await eventually("되찾아도") { back.loadError != nil }
        store.close(back)
        store.reopenClosed()
        let again = store.selected!
        await eventually("다시 열어도") { again.loadError?.contains("두 번") == true }
        #expect(server.count == 1)
        browser.reload()
        await eventually("다시 시도는 양식 없이 연다") { again.title == "양식" && again.loadError == nil && !again.isLoading }
        #expect(server.count == 1 && !again.isFormResult)
    }

    @Test func 되찾으면_그_탭이_띄운_창도_AI에게_남지_않는다() async throws {
        let server = try await TestServer(["/": (html, "<title>가</title>"), "/pop": (html, "<title>나</title>")]), session = trusted(7)
        let given = try await lend(server, to: session)
        func openPopup(_ tab: Tab) async throws -> Tab {
            _ = try await tab.webView.evaluateJavaScript("window.open('/pop'); 0")
            await eventually("창") { store.tabs.contains { $0.title == "나" && !$0.isLoading } }
            return store.tabs.first { $0.title == "나" }!
        }
        let popup = try await openPopup(given)
        #expect(session.currentTab === popup)
        // 창에서 일하는 중에 되찾아도 하던 일을 멈춘다.
        var stopped = false
        session.cancelRunning = { stopped = true }
        let back = agents.takeBack(given)
        #expect(stopped && session.isPaused && store.tabs.map(\.id) == [back.id] && agents.tabs(of: session).isEmpty)
        session.cancelRunning = nil
        session.resume()

        // 띄운 창에서 되찾으면 둘 다 돌아온다.
        let second = try #require(agents.give(back, to: session))
        await eventually("가") { second.title == "가" && !second.isLoading }
        store.select(try await openPopup(second))
        browser.takeBack(store.selected!)
        #expect(store.tabs.count == 2 && store.tabs.allSatisfy(\.rules.belongsToUser))
    }

    @Test func AI가_넘겨받은_탭을_닫아도_멈추지_않고_부탁한_일은_기다린다() async throws {
        let server = try await TestServer(["/": (html, "<title>가</title>")]), session = trusted(7), router = ToolRouter(agents: agents)
        let given = try await lend(server, to: session)
        #expect(await !call(router, session, "tabs", ["action": "close", "tab": given.id]).isError)
        #expect(!session.isPaused && store.tabs.count == 1 && store.selected?.rules.belongsToUser == true)
        // 페이지가 스스로 닫아도 돌려준다.
        await eventually("가") { store.selected!.title == "가" && !store.selected!.isLoading && store.selected!.url != nil }
        let again = try #require(agents.give(store.selected!, to: session))
        again.rules.pageDidClose(again)
        #expect(store.tabs.count == 1 && store.selected?.rules.belongsToUser == true && !session.isPaused)
        // 부탁받은 일을 하려고 되찾으면 AI는 답을 계속 기다린다.
        await eventually("가") { store.selected!.title == "가" && !store.selected!.isLoading && store.selected!.url != nil }
        let third = try #require(agents.give(store.selected!, to: session))
        session.currentTab = third
        session.handover = .init(reason: "로그인")
        session.cancelRunning = {}
        agents.takeBack(third)
        #expect(!session.isPaused && session.handover != nil)
    }

    @Test func 넘긴_탭은_고정과_다시_열기가_그대로다() async throws {
        let server = try await TestServer(["/": (html, "<title>가</title>")]), session = trusted(7)
        store.pin(store.selected!, true)
        let given = try await lend(server, to: session)
        #expect(given.isPinned)
        browser.closeTab()
        #expect(store.tabs.contains { $0 === given } && browser.notice != nil)
        store.close(given)
        store.reopenClosed()
        #expect(store.selected?.rules.belongsToUser == true && store.selected?.isPinned == true)
        #expect(agents.give(given, to: session) == nil, "닫힌 탭은 넘기지 않는다")
    }

    @Test func 넘긴_탭은_정확히_그_사이트이고_확장은_광고_차단만_돈다() {
        let session = trusted(7), rules = AITabRules(session: session, agents: agents, loan: .init(site: "naver.com"))
        for (address, stays) in [
            ("https://naver.com/a", true), ("https://www.naver.com/", true), ("https://mail.naver.com/", false), ("https://evilnaver.com/", false),
        ] { #expect(rules.staysOnSite(URL(string: address)!) == stays, "\(address)") }
        let given = store.lend(store.selected!, rules: rules)
        #expect(given.extensionSpace == .given)
        #expect(given.webView.configuration.webExtensionController !== store.returnToUser(given).webView.configuration.webExtensionController)
        for space in ExtensionSpace.allCases {
            let window = ExtensionWindow(space)
            window.data = store.data
            let count = space == .personal ? 1 : 0
            #expect(window.tabs.count == count)
        }
    }

    @Test func 넘긴_탭에서_막힌_이유를_알리고_전에_거절한_사이트도_쓸_수_있다() async throws {
        let server = try await TestServer(["/": (html, "<title>가</title>")]), session = trusted(7)
        session.refusedSites = ["127.0.0.1"]
        let given = try await lend(server, to: session)
        #expect(session.refusedSites.isEmpty)
        _ = try await given.webView.evaluateJavaScript("location.href = 'http://localhost:\(server.listener.port!.rawValue)/'; 0")
        await eventually("사용자에게 알린다") { browser.notice != nil }
        #expect(given.ai?.notices.contains { $0.contains("localhost") } == false, "AI에게 다른 사이트의 이름은 알리지 않는다")
    }

    @Test func 커서는_고른_탭을_따라가고_실제로_쓰는_탭의_AI가_멈춘다() async throws {
        let server = try await TestServer(["/": (html, "<title>가</title><input>")]), session = trusted(7), mine = store.selected!
        agents.join(session)
        let ai = agents.open(server.url("/"), for: session)
        await eventually("가") { ai.title == "가" }
        browser.window.contentView?.layoutSubtreeIfNeeded()
        browser.toggleSplit()
        store.select(ai)
        browser.window.makeFirstResponder(ai.webView)
        store.select(mine)
        #expect(browser.window.firstResponder === mine.webView)
        key("a")
        #expect(!session.isPaused)
        // AI가 조작하느라 가져간 커서는 사용자가 글을 치면 바로 돌아온다.
        agents.userFocus.lend(in: browser.window)
        browser.window.makeFirstResponder(ai.webView)
        key("a")
        #expect(browser.window.firstResponder === mine.webView && !session.isPaused)
        agents.userFocus.giveBack(from: ai.webView, isWatched: false)
        // 고르지 않은 쪽이라도 거기에 치면 그 AI가 멈춘다.
        browser.window.makeFirstResponder(ai.webView)
        key("a")
        #expect(session.isPaused)
    }

    @Test func 묶음은_마지막_탭과_함께_되살아나고_페이지가_닫은_창은_기억하지_않는다() async throws {
        let server = try await TestServer(["/": (html, "<title>가</title>")]), tab = store.selected!
        tab.webView.load(URLRequest(url: server.url("/")))
        await eventually("가") { tab.title == "가" && !tab.isLoading }
        store.group(tab, named: "여행")
        store.close([tab])
        #expect(store.groups.isEmpty)
        store.reopenClosed()
        let back = store.selected!
        #expect(store.groups.map(\.name) == ["여행"] && store.selected?.group === store.groups[0])
        let popup = store.open(server.url("/"), select: true)
        await eventually("가") { popup.title == "가" && !popup.isLoading }
        popup.rules.pageDidClose(popup)
        #expect(!store.canReopen)
        // 기록에서 지운 페이지는 닫은 탭으로도 남지 않는다.
        store.close(back)
        #expect(store.canReopen)
        store.data.forget(server.url("/"))
        #expect(!store.canReopen)
    }

    @Test func 복원하기_전에_만든_묶음과_열지_못한_주소가_남는다() async throws {
        store.group(store.selected!, named: "옛것")
        store.data.save()
        let again = TabStore(paths: paths)
        again.group(again.open(nil, select: true), named: "새것")
        again.restore()
        #expect(Set(again.groups.map(\.name)) == ["옛것", "새것"] && again.groups.allSatisfy { again.tabs(in: $0).count == 1 })

        let dead = store.open(URL(string: "http://127.0.0.1:39871/x")!, select: true)
        await eventually("열지 못함") { dead.loadError != nil }
        store.close(dead)
        store.reopenClosed()
        #expect(store.selected?.shownURL?.absoluteString == "http://127.0.0.1:39871/x" && store.selected?.isBlank == false)
    }

    @Test func 나눈_화면은_읽을_만한_너비를_지킨다() {
        func widths(_ width: Double, _ ratio: Double) -> [Double] {
            let frames = PaneContainer.frames(count: 2, ratio: ratio, in: CGSize(width: width, height: 100))
            return frames.map { Double($0.width) }
        }
        let narrowLeft: [Double] = [240, 760], narrowRight: [Double] = [760, 240], half: [Double] = [200, 200]
        #expect(widths(1007, 0.2) == narrowLeft)
        #expect(widths(1007, 0.8) == narrowRight)
        #expect(widths(407, 0.2) == half, "둘 다 담지 못하면 반으로 나눈다")
    }
}
