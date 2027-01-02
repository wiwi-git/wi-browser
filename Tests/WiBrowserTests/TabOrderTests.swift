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
        store.data.save()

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
        store.data.clearHistory()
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

    @Test func 탭을_옮기면_같은_줄_안에서만_차례가_바뀌고_다시_켜도_남는다() async throws {
        let server = try await TestServer(["/a": (html, ""), "/b": (html, ""), "/c": (html, ""), "/d": (html, "")])
        let tabs = ["/a", "/b", "/c", "/d"].map { store.open(server.url($0), select: false) }
        store.close(store.selected!)
        let (a, b, c, d) = (tabs[0], tabs[1], tabs[2], tabs[3]), ai = agents.open(nil, for: Session(id: 1))
        #expect(store.move(a, by: 2) && store.loose.map(\.id) == [b, c, a, d].map(\.id))
        #expect(store.move(d, by: -9) && store.loose.map(\.id) == [d, b, c, a].map(\.id), "끝을 넘으면 끝에 놓는다")
        #expect(!store.move(d, by: -1) && !store.move(ai, by: -1))
        store.pin(b, true)
        #expect(!store.move(b, by: 1), "고정한 탭은 고정한 탭끼리만 옮긴다")
        #expect(store.move(c, by: -1) && store.ordered.map(\.id) == [b, c, d, a, ai].map(\.id))
        await eventually("열림") { tabs.allSatisfy { $0.url != nil && !$0.isLoading } }
        store.data.save()
        let again = TabStore(paths: paths)
        again.restore()
        #expect(again.ordered.map { $0.url?.path() } == ["/b", "/c", "/d", "/a"])
    }

    @Test func 끈_거리만큼_칸을_세고_줄의_끝에서_멈춘다() {
        #expect(TabBar.steps(moved: 90, index: 1, count: 4, each: 200) == 0)
        #expect(TabBar.steps(moved: 110, index: 1, count: 4, each: 200) == 1)
        #expect(TabBar.steps(moved: 5000, index: 1, count: 4, each: 200) == 2)
        #expect(TabBar.steps(moved: -5000, index: 1, count: 4, each: 200) == -1)
    }

    /// 앱에 마우스 이벤트를 보내 끈다. 시스템 포인터는 움직이지 않는다. `releases`가 거짓이면 놓지 않는다.
    func drag(from start: NSPoint, to end: NSPoint, in window: NSWindow, releases: Bool = true) async throws {
        func send(_ type: NSEvent.EventType, _ place: NSPoint) async throws {
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
            NSApp.sendEvent(event)
            try await Task.sleep(for: .milliseconds(30))
        }
        try await send(.leftMouseDown, start)
        for step in 1...8 {
            let part = Double(step) / 8
            try await send(.leftMouseDragged, NSPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part))
        }
        if releases { try await send(.leftMouseUp, end) }
        try await Task.sleep(for: .milliseconds(100))
    }

    /// 탭 줄에서 `index`번째 탭의 가운데. 탭이 모두 가장 넓을 때만 맞다.
    func tabSpot(_ index: Int, in window: NSWindow) throws -> NSPoint {
        let content = try #require(window.contentView)
        func lists(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(lists) }
        let frame = try #require(lists(content).map { $0.convert($0.bounds, to: nil) }.first { content.bounds.height - $0.maxY < 60 && $0.height < 50 })
        return NSPoint(x: frame.minX + 8 + 214 * Double(index) + 90, y: frame.midY)
    }

    @Test func 탭을_마우스로_끌어_차례를_바꾼다() async throws {
        let a = store.selected!, b = store.open(nil, select: false), c = store.open(nil, select: false)
        browser.window.setContentSize(NSSize(width: 1280, height: 600))
        browser.window.orderFront(nil)
        defer { browser.window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(600))
        try await drag(from: tabSpot(0, in: browser.window), to: tabSpot(2, in: browser.window), in: browser.window)
        #expect(store.loose.map(\.id) == [b, c, a].map(\.id))
        try await drag(from: tabSpot(1, in: browser.window), to: tabSpot(0, in: browser.window), in: browser.window)
        #expect(store.loose.map(\.id) == [c, b, a].map(\.id))
        #expect(store.selected === c, "끈 탭을 본다")
        try await drag(from: tabSpot(0, in: browser.window), to: NSPoint(x: tabSpot(0, in: browser.window).x + 4, y: tabSpot(0, in: browser.window).y), in: browser.window)
        #expect(store.loose.map(\.id) == [c, b, a].map(\.id), "손이 떨린 것은 끌기가 아니다")
        // 놓는 이벤트를 놓치면 다음 누름이 제자리로 돌리고, 그다음부터 그대로 끌 수 있다.
        try await drag(from: tabSpot(0, in: browser.window), to: tabSpot(2, in: browser.window), in: browser.window, releases: false)
        #expect(store.loose.map(\.id) == [c, b, a].map(\.id))
        try await drag(from: tabSpot(2, in: browser.window), to: tabSpot(2, in: browser.window), in: browser.window)
        #expect(store.loose.map(\.id) == [c, b, a].map(\.id))
        try await drag(from: tabSpot(2, in: browser.window), to: tabSpot(1, in: browser.window), in: browser.window)
        #expect(store.loose.map(\.id) == [c, a, b].map(\.id) && store.selected === a)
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
        func wheels(_ view: NSView) -> [StripInputView] { ((view as? StripInputView).map { [$0] } ?? []) + view.subviews.flatMap(wheels) }
        let wheel = try #require(wheels(list).first), spot = list.convert(NSPoint(x: list.bounds.midX, y: list.bounds.midY), to: nil)
        #expect(!wheel.scroll(at: NSPoint(x: 300, y: 100), by: 90), "페이지 위의 휠은 건드리지 않는다")
        #expect(wheel.scroll(at: spot, by: 90) && list.documentVisibleRect.minX == before - 90)
        #expect(wheel.scroll(at: spot, by: -9000) && list.documentVisibleRect.maxX <= list.documentView!.frame.width)
        #expect(wheel.scroll(at: spot, by: 9000) && list.documentVisibleRect.minX == 0)
    }
}
