import AppKit
import Testing
import WebKit

@testable import WiBrowser

/// 탭을 새 창으로 떼어 내고, 창 사이를 옮기고, 창을 닫는다.
extension BrowserTests {
    private func closeOthers() { for other in browser.others { other.window.close() } }

    @Test func 탭을_새_창으로_떼어_내면_페이지가_그대로_이어진다() async throws {
        let server = try await TestServer(["/": (html, "<title>하나</title><input id=a>")])
        let stay = store.selected!, tab = store.open(server.url("/"), select: true)
        defer { closeOthers() }
        await eventually("열림") { tab.title == "하나" && !tab.isLoading }
        _ = try await tab.webView.evaluateJavaScript("window.kept = 7; document.getElementById('a').value = '쓰던 글'; 1")
        let other = try #require(browser.openInNewWindow(tab))
        #expect(store.tabs.map(\.id) == [stay.id] && store.selected === stay)
        #expect(other.store.tabs.map(\.id) == [tab.id] && other.store.selected === tab && tab.webView.window === other.window)
        #expect(try await tab.webView.evaluateJavaScript("window.kept + document.getElementById('a').value") as? String == "7쓰던 글")
        // 옮긴 뒤의 이동도 새 창의 저장소가 받고, 기록은 함께 남는다.
        _ = try await tab.webView.evaluateJavaScript("open('\(server.url("/?2"))'); 1")
        await eventually("띄운 창도 그 창에 열린다") { other.store.tabs.count == 2 && store.tabs.count == 1 }
        #expect(Set(store.allTabs.map(\.id)).count == 3)
        #expect(store.find("하나").contains { $0 === tab }, "다른 창의 탭도 찾는다")
        store.data.save()
        let again = TabStore(paths: paths)
        again.restore()
        #expect(again.tabs.contains { $0.url == server.url("/") }, "다시 켜면 한 창에 모인다")
    }

    @Test func 창_밖에_놓으면_새_창이_되고_다른_창의_탭_줄에_놓으면_합쳐진다() async throws {
        let a = store.selected!, b = store.open(nil, select: false)
        browser.window.setFrame(NSRect(x: 100, y: 200, width: 900, height: 500), display: true)
        browser.window.orderFront(nil)
        defer {
            closeOthers()
            browser.window.orderOut(nil)
        }
        try await Task.sleep(for: .milliseconds(600))
        try await drag(from: tabSpot(1, in: browser.window), to: NSPoint(x: 300, y: -80), in: browser.window)
        let other = try #require(browser.others.first)
        #expect(store.tabs.map(\.id) == [a.id] && other.store.tabs.map(\.id) == [b.id])
        // 하나뿐인 탭을 끌면 창이 생기지 않고 옮겨진다.
        #expect(other.openInNewWindow(b, at: NSPoint(x: 500, y: 600)) == nil && browser.others.count == 1)
        // 첫 창의 탭 줄에 놓으면 돌아오고, 빈 창은 닫힌다.
        other.window.setFrame(NSRect(x: 100, y: 60, width: 640, height: 400), display: true)
        // 다른 앱의 창이 이 자리를 덮고 있을 수 있다.
        browser.isUncovered = { _ in false }
        #expect(other.dropInfo(at: NSPoint(x: 400, y: browser.window.frame.maxY - 60)) == "창 옮기기", "가려진 창에는 넣지 않는다")
        browser.isUncovered = { _ in true }
        #expect(!other.drop(b, at: NSPoint(x: 200, y: 200)), "창 안에 놓은 것은 차례만 바꾼다")
        #expect(other.drop(b, at: NSPoint(x: 400, y: browser.window.frame.maxY - 60)))
        #expect(store.tabs.map(\.id) == [a.id, b.id] && store.selected === b && browser.others.isEmpty)
    }

    @Test func 창을_닫으면_그_창의_탭만_닫히고_첫_창은_이어받는다() async throws {
        let server = try await TestServer(["/1": (html, "<title>일</title>"), "/2": (html, "<title>이</title>"), "/3": (html, "<title>삼</title>")])
        let one = store.selected!, two = store.open(server.url("/2"), select: false), three = store.open(server.url("/3"), select: false)
        defer { closeOthers() }
        one.webView.load(URLRequest(url: server.url("/1")))
        await eventually("열림") { one.title == "일" && two.title == "이" && three.title == "삼" }
        let ai = agents.open(nil, for: Session(id: 1))
        let second = try #require(browser.openInNewWindow(two)), third = try #require(browser.openInNewWindow(three))
        #expect(browser.others.map(\.store.tabs.count) == [1, 1] && second.store !== third.store)
        third.closeTab()
        #expect(browser.others.count == 1 && !third.window.isVisible, "마지막 탭을 닫으면 창도 닫힌다")
        browser.reopenTab()
        #expect(store.selected?.saved.url == server.url("/3"), "닫은 탭은 어느 창에서든 되살린다")
        #expect(!browser.windowShouldClose(browser.window))
        #expect(browser.others.isEmpty && store.selected === two && store.tabs.map(\.id) == [ai.id, two.id], "AI의 탭은 그대로다")
        #expect(two.webView.window === browser.window)
        #expect(browser.windowShouldClose(browser.window), "하나 남은 창은 그냥 닫힌다")
    }

    @Test func 메뉴는_쓰는_창에_듣고_넘긴_탭은_첫_창으로_간다() async throws {
        let server = try await TestServer(["/": (html, "<title>글</title>")])
        let tab = store.open(server.url("/"), select: false)
        defer { closeOthers() }
        await eventually("열림") { tab.title == "글" && !tab.isLoading }
        let other = try #require(browser.openInNewWindow(tab)), menu = MainMenu.make(browser)
        other.becomeFront()
        MainMenu.retarget(menu, to: browser.front)
        let item = try #require(menu.items.flatMap { $0.submenu?.items ?? [] }.first { $0.action == #selector(BrowserWindow.newTab) })
        #expect(item.target === other && browser.front === other)
        other.newTab()
        #expect(other.store.tabs.count == 2 && store.tabs.count == 1)

        let session = Session(id: 1)
        agents.join(session)
        #expect(agents.canGive(tab))
        let given = try #require(agents.give(tab, to: session))
        #expect(given.store === store && session.currentTab === given && other.store.tabs.count == 1)
        #expect(!other.store.canMove(given) && other.openInNewWindow(given) == nil, "AI의 탭은 떼어 내지 않는다")
    }

    @Test func 뒤의_창이_닫혀도_쓰던_창은_그대로다() async throws {
        let server = try await TestServer(["/2": (html, "<title>이</title>"), "/3": (html, "<title>삼</title>")])
        let two = store.open(server.url("/2"), select: false), three = store.open(server.url("/3"), select: false)
        defer { closeOthers() }
        await eventually("열림") { two.title == "이" && three.title == "삼" && !two.isLoading && !three.isLoading }
        let second = try #require(browser.openInNewWindow(two)), third = try #require(browser.openInNewWindow(three))
        second.becomeFront()
        store.data.save()
        let again = TabStore(paths: paths)
        again.restore()
        #expect(again.selected?.url == server.url("/2"), "마지막에 쓰던 창의 탭을 본다")
        store.pin(three, true)
        third.window.close()
        #expect(third.isClosed && !browser.isClosed && browser.front === second, "쓰던 창이 바뀌지 않는다")
        #expect(three.store === store && three.isPinned, "고정한 탭은 첫 창으로 간다")
        #expect(second.popupAnchor?.window === second.window && browser.popupAnchor !== second.popupAnchor)
        second.window.close()
        #expect(browser.front === browser)
    }

    @Test func 묻는_창이_떠_있는_창은_이어받지_않는다() async throws {
        let server = try await TestServer(["/": (html, "<title>글</title>")]), tab = store.open(server.url("/"), select: false)
        defer { closeOthers() }
        await eventually("열림") { tab.title == "글" && !tab.isLoading }
        let other = try #require(browser.openInNewWindow(tab))
        let answer = Task { try await tab.webView.evaluateJavaScript("String(confirm('계속할까요?'))") as? String }
        await eventually("묻는다") { other.window.attachedSheet != nil }
        #expect(!browser.windowShouldClose(browser.window) && browser.others.count == 1 && browser.notice != nil)
        // 마지막 탭이 사라지면 묻던 것을 취소하고 닫는다. 기다리던 페이지가 멈추지 않는다.
        #expect(other.store.move([tab], to: store) && browser.others.isEmpty)
        #expect(try await answer.value == "false")
    }

    @Test func 새_창은_화면_밖으로_나가지_않는다() {
        let area = NSRect(x: 0, y: 50, width: 1000, height: 700), size = NSSize(width: 600, height: 400)
        #expect(BrowserWindow.frame(size: size, corner: NSPoint(x: 100, y: 600), in: area) == NSRect(x: 100, y: 200, width: 600, height: 400))
        #expect(BrowserWindow.frame(size: size, corner: NSPoint(x: 900, y: 100), in: area) == NSRect(x: 400, y: 50, width: 600, height: 400))
        #expect(BrowserWindow.frame(size: NSSize(width: 2000, height: 900), corner: .zero, in: area) == area)
    }
}
