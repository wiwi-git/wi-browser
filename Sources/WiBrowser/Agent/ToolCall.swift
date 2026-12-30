import Foundation
import WiProtocol

/// 도구 호출 하나. 도구는 이것을 통해서만 탭을 찾고, 권한을 얻고, 결과를 만든다.
@MainActor
struct ToolCall {
    let agents: Agents
    let session: Session
    let arguments: ToolArguments
    var store: TabStore { agents.store }
    var gate: PolicyGate { agents.gate }

    // MARK: 값

    /// 지정한 탭. 생략하면 마지막으로 쓴 탭이다.
    func tab() throws -> Tab {
        guard let id = arguments.integer("tab") else {
            guard let tab = session.currentTab else { throw ToolError("no_tab", "열린 탭이 없습니다. navigate로 시작하세요.") }
            return tab
        }
        guard let tab = store.tabs.first(where: { $0.id == id && $0.owner === session }) else {
            throw ToolError("no_tab", "이 세션이 연 탭이 아닙니다: \(id)")
        }
        session.currentTab = tab
        return tab
    }

    func ref() throws -> ElementRef { try ref(arguments.string("ref")) }

    func optionalRef(_ name: String = "ref") throws -> ElementRef? { try arguments.string(name).map(ref) }

    func required(_ name: String) throws -> String {
        guard let value = arguments.string(name) else { throw ToolError("bad_arguments", "\(name)이(가) 필요합니다.") }
        return value
    }

    func ref(_ ref: String?) throws -> ElementRef {
        guard let ref, let parsed = ElementRef(ref) else {
            throw ToolError("bad_ref", "ref는 snapshot이 준 e12 또는 f1e2 형식이어야 합니다.")
        }
        return parsed
    }

    /// 그림을 찍은 때와 같은 화면의 안쪽인지 본다.
    func checkPoint(_ point: CGPoint, in tab: Tab) throws {
        let size = tab.page.viewport
        guard CGRect(origin: .zero, size: size).contains(point) else {
            throw ToolError("bad_arguments", "화면 밖의 좌표입니다. screenshot으로 다시 확인하세요.")
        }
        if let shot = tab.page.shotSize, shot != CGSize(width: size.width.rounded(), height: size.height.rounded()) {
            throw ToolError("stale_ref", "그림을 찍은 뒤 창 크기가 바뀌었습니다. screenshot을 다시 찍으세요.")
        }
    }

    /// 활동 패널에 지금 하는 일을 덧붙인다. 디스크에도 30일 남으므로 입력한 글과 페이지의 내용은 넘기지 않는다.
    func note(_ detail: String) { session.note(detail) }

    // MARK: 권한

    func checkRead(_ tab: Tab) throws { try gate.checkRead(tab.page) }

    func authorize(_ tab: Tab, _ act: Risk.Act = .click, _ read: () async throws -> Intent) async throws -> Authorization {
        try await gate.authorize(session, tab, act) { [try await read()] }
    }

    // MARK: 이동

    /// 이동을 시작하고, 이전 페이지를 새 페이지로 착각하지 않도록 문서가 바뀔 때까지 기다린다.
    func load(in tab: Tab, timeout: Double, _ start: () -> Void) async throws {
        let old = Set(tab.page.frames.keys), oldURL = tab.webView.url, notices = tab.ai?.notices.count
        let end = ContinuousClock.now + .seconds(timeout)
        tab.clearError()
        start()
        while ContinuousClock.now < end, tab.loadError == nil, tab.ai?.notices.count == notices {
            let isNew = old.isDisjoint(with: tab.page.frames.keys)
            // 주소만 바뀐 이동은 새 문서를 읽는 중이 아닐 때 끝난 것으로 본다.
            if isNew || tab.webView.url != oldURL && !tab.webView.isLoading { return }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    // MARK: 조작

    /// 조작하고, 바뀐 부분을 돌려준다.
    func act(on tab: Tab, _ action: () async throws -> Void) async throws -> ToolOutput {
        let before = tab.page.lastSnapshot
        try await perform(on: tab, action)
        return try await changes(in: tab, since: before)
    }

    /// 사용자가 쓰던 입력 위치를 지키면서 조작한다.
    func perform(on tab: Tab, _ action: () async throws -> Void) async throws {
        let window = tab.webView.window
        let responder = window?.firstResponder
        defer {
            if store.selected !== tab, let responder, window?.firstResponder === tab.webView {
                window?.makeFirstResponder(responder)
            }
        }
        try Task.checkCancellation()
        try await action()
        try await Task.sleep(for: .milliseconds(100))
    }

    func press(_ ref: ElementRef, count: Int = 1, with permit: Authorization) async throws {
        let (points, permit) = try await aim(with: permit) { try await spot(ref, in: permit.tab) }
        try await InputDriver.click(at: points[0], with: permit)
        for nth in 1..<count {
            // 첫 번째 클릭이 그 자리에 다른 버튼을 띄웠을 수 있다.
            let now = try? await PageReader.intents(at: points, in: permit.tab.page)
            guard let now, permit.covers(now) else {
                throw ToolError("stale_ref", "첫 번째 클릭은 했고, 그 자리가 바뀌어 두 번째는 누르지 않았습니다. snapshot을 다시 호출하세요.")
            }
            try await InputDriver.click(at: points[0], nth: nth + 1, with: permit)
        }
    }

    func press(at point: CGPoint, with permit: Authorization) async throws {
        let (points, permit) = try await aim(with: permit) { ([point], nil) }
        try await InputDriver.click(at: points[0], with: permit)
    }

    /// 사이트가 만든 메뉴를 연다. 맥의 메뉴는 뜨지 않는다.
    func rightPress(_ ref: ElementRef, with permit: Authorization) async throws {
        let (points, permit) = try await aim(with: permit) { try await spot(ref, in: permit.tab) }
        let page = permit.tab.page
        await PageReader.blockMenu(true, in: page)
        let result = await Result { try await InputDriver.rightClick(at: points[0], with: permit) { await PageReader.hasReleased(page) } }
        await PageReader.blockMenu(false, in: page)
        try result.get()
    }

    func spot(_ ref: ElementRef, in tab: Tab) async throws -> (points: [CGPoint], box: CGRect?) {
        let (point, spot) = try await PageReader.locate(ref, in: tab.page)
        return ([point], spot.box?.rect)
    }

    /// 마우스를 첫 자리로 옮기고, 조작할 자리와 그 자리에 맞는 허가를 돌려준다.
    /// 마우스를 올리면 메뉴가 접혀 요소가 밀리거나 없던 버튼이 나타난다. 그래서 자리와 요소를 다시 보고,
    /// 허가받은 것과 다르게 위험해졌으면 권한 검사부터 다시 한다.
    func aim(
        with permit: Authorization, at find: () async throws -> (points: [CGPoint], box: CGRect?)
    ) async throws -> (points: [CGPoint], permit: Authorization) {
        let tab = permit.tab, first = try await find()
        await pointCursor(in: tab, at: first.points[0], box: first.box)
        try Task.checkCancellation()
        try await InputDriver.settle(at: first.points[0], with: permit)
        var points = first.points
        func read() async throws -> [Intent] {
            points = try await find().points
            let targets = try await PageReader.intents(at: points, in: tab.page)
            if case .point = permit.act { return targets }
            // 누르면 맥의 메뉴가 떠서 앱이 멈춘다.
            if targets[0].tag == "select" { throw ToolError("use_select", "그 자리에 드롭다운이 있습니다. select로 고르세요.") }
            return targets
        }
        if permit.covers(try await read()) { return (points, permit) }
        let renewed = try await gate.authorize(session, tab, permit.act) {
            // 사용자가 승인하러 마우스를 움직이면 올려야 보이는 버튼이 사라지므로, 다시 올리고 본다.
            try await InputDriver.settle(at: points[0], with: permit)
            return try await read()
        }
        return (points, renewed)
    }

    /// 지금 선택된 곳에 키를 보낸다. 무엇이 키를 받는지 보고 권한을 검사한다.
    func pressKey(_ key: String, in tab: Tab) async throws {
        let permit = try await authorize(tab, .key(key)) { try await PageReader.focused(tab.page) }
        try await perform(on: tab) { try InputDriver.press(key, with: permit) }
    }

    /// 칸의 글을 바꾼다. 글을 쓸 수 있는 칸인지는 부르기 전에 `checkWritable`로 확인한다.
    func write(_ text: String, into ref: ElementRef, append: Bool = false, in tab: Tab) async throws {
        let permit = try await authorize(tab) { try await PageReader.intent(of: ref, in: tab.page) }
        try await perform(on: tab) {
            try await focus(ref, with: permit)
            try InputDriver.insert(text, replacing: !append, with: permit)
        }
    }

    /// 보이지 않지만 이미 키를 받고 있는 칸에 쓴다. 누르지 않는 것만 다르고 권한 검사는 같다.
    func writeFocused(_ text: String, into ref: ElementRef, append: Bool, in tab: Tab) async throws {
        let permit = try await authorize(tab) { try await PageReader.focused(tab.page) }
        try await perform(on: tab) {
            // 승인을 기다리는 사이 다른 칸으로 옮겨 갔을 수 있다.
            guard try await PageReader.takesKeys(ref, in: tab.page), permit.covers([try await PageReader.focused(tab.page)]) else {
                throw ToolError("no_focus", "그사이 다른 칸이 선택되어 쓰지 않았습니다. snapshot을 다시 확인하세요.")
            }
            try InputDriver.insert(text, replacing: !append, with: permit)
        }
    }

    /// 글을 쓸 수 있는 칸인지 본다. 읽기 전용 칸은 선택은 되지만 글이 들어가지 않는다.
    func checkWritable(_ spot: PageReader.Spot) throws {
        guard spot.editable == true, spot.disabled != true, spot.readonly != true else {
            throw ToolError("not_editable", "글을 입력할 수 있는 칸이 아닙니다. 읽기 전용이면 옆의 버튼이나 달력으로 바꾸세요.")
        }
    }

    /// 드롭다운의 항목을 고른다.
    func choose(_ option: String, from ref: ElementRef, in tab: Tab) async throws {
        let host = try await PageReader.host(of: ref, in: tab.page)
        let permit = try await authorize(tab) { Intent(tag: "select", host: host) }
        try await perform(on: tab) {
            if let (point, spot) = try? await PageReader.locate(ref, in: tab.page) {
                await pointCursor(in: tab, at: point, box: spot.box?.rect)
            }
            try Task.checkCancellation()
            try await PageReader.select(option, ref, in: tab.page, with: permit)
        }
    }

    func focus(_ ref: ElementRef, with permit: Authorization) async throws {
        try await press(ref, with: permit)
        for _ in 0..<20 {
            try await Task.sleep(for: .milliseconds(50))
            if try await PageReader.hasFocus(ref, in: permit.tab.page) { return }
        }
        throw ToolError("no_focus", "입력칸이 선택되지 않았습니다. snapshot을 다시 확인하세요.")
    }

    func pointCursor(in tab: Tab, at point: CGPoint, box: CGRect?) async {
        let scale = tab.page.scale
        let watched = store.panes.contains { $0 === tab } && tab.webView.window?.occlusionState.contains(.visible) == true
        await tab.ai?.cursor(in: tab.webView).move(
            to: CGPoint(x: point.x * scale, y: point.y * scale),
            box: box?.applying(CGAffineTransform(scaleX: scale, y: scale)), watched: watched)
    }
}
