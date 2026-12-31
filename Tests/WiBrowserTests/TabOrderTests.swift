import AppKit
import Testing

@testable import WiBrowser

/// 탭 고정, 묶음, 찾기, 다시 열기.
extension BrowserTests {
    @Test func 고정과_묶음은_차례를_바꾸고_다시_켜도_남는다() async throws {
        let a = store.selected!, b = store.open(nil, select: false), c = store.open(nil, select: false), d = store.open(nil, select: false)
        let ai = agents.open(nil, for: Session(id: 1))
        store.pin(d, true)
        browser.askName = { _, _ in "여행" }
        await browser.newGroup(with: c)
        let group = try #require(store.groups.first)
        #expect(store.ordered.map(\.id) == [d, c, a, b, ai].map(\.id))
        store.collapse(group, true)
        #expect(store.ordered.map(\.id) == [d, a, b, ai].map(\.id), "접은 묶음은 건너뛴다")
        store.select(c)
        #expect(store.ordered.contains { $0 === c }, "보고 있는 탭은 접어도 남는다")
        browser.nextTab()
        #expect(store.selected === a)
        browser.askName = { _, current in current + " 계획" }
        await browser.rename(group)
        store.save()

        let again = TabStore(paths: paths)
        again.restore()
        #expect(again.groups.map(\.name) == ["여행 계획"] && again.groups[0].isCollapsed)
        #expect(again.pinned.count == 1 && again.tabs(in: again.groups[0]).count == 1 && again.loose.count == 2)

        // 묶음에 넣으면 고정이 풀리고, 고정하면 묶음에서 빠진다. 빈 묶음은 사라진다.
        store.move(d, to: group)
        #expect(!d.isPinned && store.tabs(in: group).count == 2)
        store.pin(d, true)
        store.pin(c, true)
        #expect(store.groups.isEmpty && c.group == nil)
    }

    @Test func 묶음을_풀어도_탭은_남고_취소하면_만들지_않는다() async throws {
        let tab = store.selected!
        browser.askName = { _, _ in nil }
        await browser.newGroup(with: tab)
        #expect(store.groups.isEmpty)
        store.group(tab, named: "일")
        store.ungroup(store.groups[0])
        #expect(store.groups.isEmpty && store.tabs.count == 1 && store.loose.count == 1)
        store.group(tab, named: "일")
        store.close(tab)
        #expect(store.groups.isEmpty, "마지막 탭을 닫으면 묶음도 사라진다")
    }

    @Test func 고정한_탭은_단축키로_닫히지_않는다() {
        let tab = store.selected!
        browser.togglePin()
        browser.closeTab()
        #expect(store.selected === tab && browser.notice != nil)
        browser.togglePin()
        browser.closeTab()
        #expect(store.selected !== tab)
    }

    @Test func 닫은_탭을_있던_자리에_다시_연다() async throws {
        let server = try await TestServer(["/1": (html, "<title>하나</title>"), "/2": (html, "<title>둘</title>")])
        let tab = store.selected!
        for (path, title) in [("/1", "하나"), ("/2", "둘")] {
            tab.webView.load(URLRequest(url: server.url(path)))
            await eventually("열림") { tab.title == title && !tab.isLoading }
        }
        let other = store.open(nil, select: true)
        store.group(tab, named: "글")
        store.move(other, to: store.groups[0])
        store.close(tab)
        #expect(store.canReopen)
        browser.reopenTab()
        let back = store.selected!
        #expect(store.tabs.map(\.id) == [back.id, other.id] && back.group === store.groups[0])
        await eventually("뒤로 가기까지 돌아온다") { back.title == "둘" && back.canGoBack }
        // 빈 탭과 AI의 탭은 되살리지 않고, 기록을 지우면 잊는다.
        store.close(other)
        store.close(agents.open(server.url("/1"), for: Session(id: 1)))
        #expect(!store.canReopen)
        store.close(back)
        store.clearHistory()
        #expect(!store.canReopen)
        browser.reopenTab()
        #expect(browser.notice != nil)
    }

    @Test func 열린_탭을_제목과_주소로_찾는다() async throws {
        let server = try await TestServer(["/한글".addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!: (html, "<title>제주 여행 일정</title>")])
        let tab = store.selected!
        tab.webView.load(URLRequest(url: server.url("/한글".addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!)))
        await eventually("열림") { tab.title.contains("제주") }
        store.open(nil, select: false)
        #expect(store.find("").count == 2)
        #expect(store.find("여행 127").map(\.id) == [tab.id] && store.find("한글").map(\.id) == [tab.id])
        #expect(store.find("부산").isEmpty)
    }

    @Test func 탭이_많아지면_탭_줄의_탭이_좁아지다가_멈춘다() {
        #expect(TabBar.tabWidth(count: 2, groups: 0, in: 1200) == 210)
        #expect((111..<209).contains(TabBar.tabWidth(count: 8, groups: 1, in: 1200)))
        #expect(TabBar.tabWidth(count: 40, groups: 1, in: 1200) == 110)
        #expect(TabBar.tabWidth(count: 0, groups: 0, in: 0) == 110)
    }

    @Test func 창을_좁혀도_보는_탭이_보이고_세로_휠로_탭_줄을_넘긴다() async throws {
        func lists(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(lists) }
        for _ in 0..<9 { store.open(nil, select: true) }
        browser.window.setContentSize(NSSize(width: 1280, height: 600))
        browser.window.orderFront(nil)
        defer { browser.window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(600))
        browser.window.setContentSize(NSSize(width: 640, height: 600))
        try await Task.sleep(for: .milliseconds(600))
        let content = try #require(browser.window.contentView)
        let list = try #require(lists(content).first { list in
            let frame = list.convert(list.bounds, to: nil)
            return content.bounds.height - frame.maxY < 60 && frame.height < 50
        })
        #expect(list.documentVisibleRect.maxX >= list.documentView!.frame.width - 10, "\(list.documentVisibleRect)")
        let before = list.documentVisibleRect.minX
        #expect(before > 300)
        func wheels(_ view: NSView) -> [WheelView] { ((view as? WheelView).map { [$0] } ?? []) + view.subviews.flatMap(wheels) }
        let wheel = try #require(wheels(list).first), spot = list.convert(NSPoint(x: list.bounds.midX, y: list.bounds.midY), to: nil)
        #expect(!wheel.scroll(at: NSPoint(x: 300, y: 100), by: 90), "페이지 위의 휠은 건드리지 않는다")
        #expect(wheel.scroll(at: spot, by: 90) && list.documentVisibleRect.minX == before - 90)
        #expect(wheel.scroll(at: spot, by: -9000) && list.documentVisibleRect.maxX <= list.documentView!.frame.width)
        #expect(wheel.scroll(at: spot, by: 9000) && list.documentVisibleRect.minX == 0)
    }
}
