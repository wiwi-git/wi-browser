import AppKit
import WiProtocol

@MainActor
final class ToolRouter {
    private let store: TabStore
    init(store: TabStore) { self.store = store }

    /// 일시정지했을 때 다시 시작하기를 기다리는 시간.
    var pauseWait = 45.0

    private static let titles = [
        "navigate": "이동", "snapshot": "읽기", "read_text": "본문 읽기", "screenshot": "화면 보기", "click": "클릭",
        "click_at": "좌표 클릭", "type": "입력", "select": "선택", "press": "키", "scroll": "스크롤", "wait_for": "기다리기",
        "upload": "파일 첨부", "tabs": "탭", "ask_user": "도움 요청",
    ]

    func handle(_ request: ToolRequest, session: Session) async -> ToolResponse {
        store.join(session)
        session.introduce(request.client)
        session.askUntil = .now + .seconds(50)
        let entry = session.begin(Self.titles[request.tool] ?? "알 수 없는 도구")
        do {
            try await waitWhilePaused(request.tool, session)
            let task = Task {
                try await store.gate.admit(session)
                return try await run(request.tool, request.args, session)
            }
            session.cancelRunning = { task.cancel() }
            defer { session.cancelRunning = nil }
            let output = try await task.value
            entry.finish(.done)
            return ToolResponse(
                id: request.id, text: output.text, isError: false, image: output.image?.base64EncodedString())
        } catch {
            let error = session.isPaused
                ? ToolError("paused", "사용자가 멈췄습니다(\(session.pauseReason ?? "")). 방금 동작은 일부만 실행됐을 수 있습니다. 다른 방법을 찾지 말고 기다리세요.")
                : error
            entry.finish(.failed((error as? ToolError)?.code ?? "오류"))
            return ToolResponse(id: request.id, text: "\(error)", isError: true)
        }
    }

    func end(_ session: Session) { store.leave(session) }

    private func waitWhilePaused(_ tool: String, _ session: Session) async throws {
        if session.handover != nil, tool != "ask_user" {
            throw ToolError("paused", "사용자에게 넘긴 상태입니다. ask_user를 다시 호출해 끝날 때까지 기다리세요.")
        }
        guard session.isPaused else { return }
        let end = ContinuousClock.now + .seconds(pauseWait)
        while session.isPaused {
            guard session.connected, ContinuousClock.now < end else { throw ToolError("paused", "") }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw ToolError("resumed", "사용자가 다시 시작했습니다. 그동안 페이지가 바뀌었을 수 있으니 snapshot부터 다시 하세요.")
    }

    private func run(
        _ tool: String, _ args: ToolArguments, _ session: Session
    ) async throws -> (text: String, image: Data?) {
        if tool == "screenshot" {
            let tab = try tab(args, session)
            var area: CGRect?
            if let ref = args.ref { area = try await PageReader.rect(try parse(ref), in: tab) }
            let shot = try await Screenshot.take(tab, of: area)
            try store.gate.checkRead(host(tab))
            if area == nil { tab.shotSize = shot.size }
            let size = "\(Int(shot.size.width))x\(Int(shot.size.height))"
            return ("탭 \(tab.id) · \(size)\(area == nil ? "" : " (요소만 찍음. 좌표는 click_at에 쓸 수 없음)")", shot.data)
        }
        return (try await text(tool, args, session), nil)
    }

    private func host(_ tab: Tab) -> String { tab.webView.url?.host() ?? "" }

    /// 무엇을 누르는지 앱이 직접 확인하고 권한을 검사한다. 사용자를 기다리는 동안 내용이 바뀌면 거절한다.
    private func authorize(
        _ tab: Tab, _ session: Session, key: String? = nil, _ read: () async throws -> Intent
    ) async throws {
        while true {
            let intent = try await read()
            let risk = Risk.of(intent, key: key)
            let top = host(tab)
            var hosts = [top]
            if let inner = intent.host, !inner.isEmpty, inner != top { hosts.append(inner) }
            guard try await store.gate.checkAct(session, hosts: hosts, intent: intent, risk: risk) else { return }
            // 사이트만 허용받았으면, 기다리는 동안 버튼이 바뀌었을 수 있으니 처음부터 다시 본다.
            if risk == nil { continue }
            guard host(tab) == top, try await read() == intent else {
                throw ToolError("stale_ref", "승인을 기다리는 동안 페이지가 바뀌어 실행하지 않았습니다. snapshot을 다시 호출하세요.")
            }
            tab.lastApproval = .now
            return
        }
    }

    private func pointCursor(_ tab: Tab, at point: CGPoint, box: CGRect?) async {
        let scale = tab.webView.pageZoom * tab.webView.magnification
        let watched = store.selected === tab && tab.webView.window?.occlusionState.contains(.visible) == true
        await tab.cursor?.move(
            to: CGPoint(x: point.x * scale, y: point.y * scale),
            box: box?.applying(CGAffineTransform(scaleX: scale, y: scale)), watched: watched)
    }

    private func text(_ tool: String, _ args: ToolArguments, _ session: Session) async throws -> String {
        switch tool {
        case "navigate":
            let url = try PolicyGate.checkedURL(args.url)
            session.note((url.host() ?? "") + url.path())
            try await store.gate.checkNavigate(session, url)
            let tab: Tab
            if args.newTab == true || (args.tab == nil && session.currentTab == nil) {
                tab = store.open(url, profile: .ai, owner: session, select: store.followsAI)
            } else {
                tab = try self.tab(args, session)
                tab.clearError()
                tab.webView.load(URLRequest(url: url))
                // 이전 페이지를 새 페이지로 착각하지 않도록 문서가 바뀔 때까지 기다린다.
                let old = Set(tab.frames.keys)
                for _ in 0..<100 where tab.loadError == nil && !old.isDisjoint(with: tab.frames.keys) {
                    try await Task.sleep(for: .milliseconds(100))
                }
            }
            session.currentTab = tab
            let (snapshot, settled) = try await PageReader.settle(tab, timeout: 10)
            return try report(tab, snapshot, limit: Snapshot.defaultLimit, settled: settled)

        case "snapshot":
            let tab = try tab(args, session)
            let limit = args.full == true ? Snapshot.fullLimit : Snapshot.defaultLimit
            if let ref = args.ref {
                let part = try await PageReader.snapshot(tab, root: try parse(ref))
                return try page(tab, Snapshot.fit(part.lines, limit: limit))
            }
            let (snapshot, settled) = try await PageReader.settle(tab, timeout: 5)
            return try report(tab, snapshot, limit: limit, settled: settled)

        case "click":
            let tab = try tab(args, session)
            let ref = try parse(args.ref)
            let (_, spot) = try await PageReader.locate(ref, in: tab)
            session.note("\"\(spot.name ?? "")\"")
            if spot.disabled == true { throw ToolError("disabled", "지금은 누를 수 없는 요소입니다.") }
            if spot.tag == "select" { throw ToolError("use_select", "드롭다운은 select로 고르세요.") }
            try await authorize(tab, session) { try await self.intent(ref, in: tab) }
            return try await act(on: tab, session) {
                let (point, spot) = try await PageReader.locate(ref, in: tab)
                await pointCursor(tab, at: point, box: spot.box?.rect)
                try Task.checkCancellation()
                try await InputDriver.click(at: point, in: tab.webView, count: args.double == true ? 2 : 1)
            }

        case "type":
            let tab = try tab(args, session)
            let ref = try parse(args.ref)
            guard let text = args.text else { throw ToolError("bad_arguments", "text가 필요합니다.") }
            let (_, spot) = try await PageReader.locate(ref, in: tab)
            session.note("\"\(spot.name ?? "")\" (\(text.count)자)")
            try PolicyGate.checkTyping(secret: spot.secret == true)
            guard spot.editable == true, spot.disabled != true else {
                throw ToolError("not_editable", "글을 입력할 수 있는 칸이 아닙니다.")
            }
            try await authorize(tab, session) { try await self.intent(ref, in: tab) }
            let before = tab.lastSnapshot
            try await perform(on: tab) {
                try await focus(ref, in: tab)
                try InputDriver.insert(text, replacing: args.append != true, in: tab.webView)
            }
            if args.submit == true {
                try await Task.sleep(for: .milliseconds(100))
                try await authorize(tab, session, key: "Enter") { try await PageReader.focused(tab) }
                try await perform(on: tab) { try InputDriver.press("Enter", in: tab.webView) }
            }
            return try await changes(tab, session, from: before)

        case "read_text":
            let tab = try tab(args, session)
            _ = try await PageReader.settle(tab, timeout: 5)
            let text = try await PageReader.text(tab)
            let start = min(max(args.offset ?? 0, 0), text.count)
            let part = text.dropFirst(start).prefix(Snapshot.defaultLimit)
            let end = start + part.count
            let more = end < text.count ? "\n(전체 \(text.count)자 중 \(start)–\(end). 이어 읽기: offset \(end))" : ""
            return try page(tab, part + more)

        case "select":
            let tab = try tab(args, session)
            guard let option = args.option else { throw ToolError("bad_arguments", "option이 필요합니다.") }
            let ref = try parse(args.ref)
            session.note("\"\(option)\"")
            let host = try await PageReader.host(of: ref, in: tab)
            try await authorize(tab, session) { Intent(tag: "select", host: host) }
            return try await act(on: tab, session) {
                if let (point, spot) = try? await PageReader.locate(ref, in: tab) {
                    await pointCursor(tab, at: point, box: spot.box?.rect)
                }
                try Task.checkCancellation()
                try await PageReader.select(option, ref, in: tab)
            }

        case "press":
            let tab = try tab(args, session)
            guard let key = args.key else { throw ToolError("bad_arguments", "key가 필요합니다.") }
            _ = try InputDriver.parseKey(key)
            session.note(key)
            let before = tab.lastSnapshot
            if let ref = try args.ref.map(parse), !(try await PageReader.hasFocus(ref, in: tab)) {
                guard try await PageReader.locate(ref, in: tab).spot.editable == true else {
                    throw ToolError("no_focus", "글을 쓰는 칸만 ref로 선택할 수 있습니다. ref 없이 누르거나 click을 쓰세요.")
                }
                try await authorize(tab, session) { try await self.intent(ref, in: tab) }
                try await perform(on: tab) { try await focus(ref, in: tab) }
            }
            try await authorize(tab, session, key: key) { try await PageReader.focused(tab) }
            try await perform(on: tab) { try InputDriver.press(key, in: tab.webView) }
            return try await changes(tab, session, from: before)

        case "scroll":
            let tab = try tab(args, session)
            let amount = min(max(args.amount ?? 0.8, 0.05), 20)
            let step: (Double, Double) = switch args.direction {
            case "down": (0, amount)
            case "up": (0, -amount)
            case "right": (amount, 0)
            case "left": (-amount, 0)
            default: throw ToolError("bad_arguments", "direction은 down, up, left, right 중 하나입니다.")
            }
            let result = try await PageReader.scroll(try args.ref.map(parse), x: step.0, y: step.1, in: tab)
            let (after, settled) = try await PageReader.settle(tab, timeout: 4)
            tab.lastSnapshot = after
            let visible = after.lines.filter(\.inView)
            return try page(
                tab, Snapshot.fit(visible, limit: Snapshot.defaultLimit),
                note: "보이는 부분 · 위치 \(result.percent)%" + (result.moved ? "" : " · 더 움직일 수 없음")
                    + (settled ? "" : " · loading: true"))

        case "wait_for":
            let tab = try tab(args, session)
            guard args.text?.isEmpty == false || args.refGone != nil else {
                throw ToolError("bad_arguments", "text나 ref_gone이 필요합니다.")
            }
            let gone = try args.refGone.map(parse)
            let seconds = min(max(args.timeout ?? 10, 0.2), 30)
            let end = ContinuousClock.now + .seconds(seconds)
            while true {
                if let error = tab.loadError { throw ToolError("load_failed", error) }
                var met = true
                if let gone { met = !(await PageReader.exists(gone, in: tab)) }
                if met, let text = args.text, !text.isEmpty {
                    met = (try? await PageReader.snapshot(tab))?.lines.contains { $0.text.localizedCaseInsensitiveContains(text) } == true
                }
                if met { return try await changes(tab, session, from: tab.lastSnapshot) }
                guard ContinuousClock.now < end else {
                    throw ToolError("timeout", "\(seconds.formatted())초 동안 조건이 맞지 않았습니다. snapshot으로 상태를 확인하세요.")
                }
                try await Task.sleep(for: .milliseconds(200))
            }

        case "click_at":
            let tab = try tab(args, session)
            guard let x = args.x, let y = args.y else { throw ToolError("bad_arguments", "x와 y가 필요합니다.") }
            let point = CGPoint(x: x, y: y)
            let scale = tab.webView.pageZoom * tab.webView.magnification
            let size = CGSize(width: tab.webView.bounds.width / scale, height: tab.webView.bounds.height / scale)
            guard CGRect(origin: .zero, size: size).contains(point) else {
                throw ToolError("bad_arguments", "화면 밖의 좌표입니다. screenshot으로 다시 확인하세요.")
            }
            if let shot = tab.shotSize, shot != CGSize(width: size.width.rounded(), height: size.height.rounded()) {
                throw ToolError("stale_ref", "그림을 찍은 뒤 창 크기가 바뀌었습니다. screenshot을 다시 찍으세요.")
            }
            let hit = try await PageReader.intent(at: point, in: tab)
            session.note(hit.name.isEmpty ? "(\(Int(x)), \(Int(y)))" : "\"\(hit.name)\"")
            if hit.tag == "select" { throw ToolError("use_select", "드롭다운은 snapshot의 ref와 select로 고르세요.") }
            try await authorize(tab, session) { try await PageReader.intent(at: point, in: tab) }
            return try await act(on: tab, session) {
                await pointCursor(tab, at: point, box: nil)
                try Task.checkCancellation()
                try await InputDriver.click(at: point, in: tab.webView)
            }

        case "upload":
            let tab = try tab(args, session)
            let ref = try parse(args.ref)
            let file = try PolicyGate.checkedFile(args.path)
            let host = try await PageReader.host(of: ref, in: tab)
            // 누를 수 없는 요소면 사용자에게 묻기 전에 알린다.
            _ = try await PageReader.locate(ref, in: tab)
            session.note(file.url.lastPathComponent)
            try await store.gate.checkUpload(session, host: host, file: file)
            let (point, spot) = try await PageReader.locate(ref, in: tab)
            tab.approvedUpload = (file.url, host)
            defer { tab.approvedUpload = nil }
            return try await act(on: tab, session) {
                await pointCursor(tab, at: point, box: spot.box?.rect)
                try Task.checkCancellation()
                try await InputDriver.click(at: point, in: tab.webView)
                for _ in 0..<40 where tab.approvedUpload != nil { try await Task.sleep(for: .milliseconds(50)) }
                if tab.approvedUpload != nil {
                    throw ToolError("no_file_field", "눌러도 파일을 요청하지 않는 요소입니다. 파일 칸이나 첨부 버튼의 ref를 쓰세요.")
                }
            }

        case "tabs":
            switch args.action {
            case "list": break
            case "close": store.close(try tab(args, session))
            default: throw ToolError("bad_arguments", "action은 list 또는 close입니다.")
            }
            let mine = store.tabs.filter { $0.owner === session }
            if mine.isEmpty { return "열린 탭이 없습니다." }
            return fenced(mine.map {
                let blocked = store.gate.permissions.level($0.url?.host() ?? "") == .block
                return "탭 \($0.id)\($0 === session.currentTab ? " (현재)" : "") · "
                    + (blocked ? "차단한 사이트" : "\($0.label) · \($0.url?.absoluteString ?? "")")
            }.joined(separator: "\n"))

        case "ask_user":
            guard let reason = args.reason, !reason.isEmpty else { throw ToolError("bad_arguments", "reason이 필요합니다.") }
            if args.tab != nil { _ = try tab(args, session) }
            session.note(reason)
            if session.handover == nil {
                session.handover = Session.Handover(reason: PolicyGate.oneLine(reason, 300))
                NSApp.requestUserAttention(.informationalRequest)
            }
            while session.handover?.done == nil {
                guard ContinuousClock.now < session.askUntil else {
                    return "사용자가 아직 하고 있습니다. ask_user를 다시 호출해 계속 기다리세요."
                }
                try await Task.sleep(for: .milliseconds(200))
            }
            let done = session.handover?.done == true
            session.handover = nil
            guard done else { throw ToolError("denied", "사용자가 하지 않기로 했습니다. 다른 방법으로 시도하지 말고 알리세요.") }
            return "사용자가 마쳤습니다. snapshot으로 확인하세요."

        default:
            throw ToolError("unknown_tool", "없는 도구입니다: \(tool)")
        }
    }

    private func tab(_ args: ToolArguments, _ session: Session) throws -> Tab {
        if let id = args.tab {
            guard let tab = store.tabs.first(where: { $0.id == id && $0.owner === session }) else {
                throw ToolError("no_tab", "이 세션이 연 탭이 아닙니다: \(id)")
            }
            session.currentTab = tab
            return tab
        }
        guard let tab = session.currentTab else { throw ToolError("no_tab", "열린 탭이 없습니다. navigate로 시작하세요.") }
        return tab
    }

    private func parse(_ ref: String?) throws -> ElementRef {
        guard let ref, let parsed = ElementRef(ref) else {
            throw ToolError("bad_ref", "ref는 snapshot이 준 e12 또는 f1e2 형식이어야 합니다.")
        }
        return parsed
    }

    /// 요소를 누르면 반응할 것. 안쪽에 다른 버튼이 있으면 그 버튼이다.
    private func intent(_ ref: ElementRef, in tab: Tab) async throws -> Intent {
        try await PageReader.intent(at: try await PageReader.locate(ref, in: tab).point, in: tab)
    }

    private func focus(_ ref: ElementRef, in tab: Tab) async throws {
        let (point, spot) = try await PageReader.locate(ref, in: tab)
        await pointCursor(tab, at: point, box: spot.box?.rect)
        try Task.checkCancellation()
        try await InputDriver.click(at: point, in: tab.webView)
        for _ in 0..<20 {
            try await Task.sleep(for: .milliseconds(50))
            if try await PageReader.hasFocus(ref, in: tab) { return }
        }
        throw ToolError("no_focus", "입력칸이 선택되지 않았습니다. snapshot을 다시 확인하세요.")
    }

    private func act(on tab: Tab, _ session: Session, _ action: () async throws -> Void) async throws -> String {
        let before = tab.lastSnapshot
        try await perform(on: tab, action)
        return try await changes(tab, session, from: before)
    }

    private func perform(on tab: Tab, _ action: () async throws -> Void) async throws {
        let window = tab.webView.window
        let responder = window?.firstResponder
        defer {
            // 사용자가 쓰던 입력 위치를 AI 탭이 가져갔으면 돌려놓는다.
            if store.selected !== tab, let responder, window?.firstResponder === tab.webView {
                window?.makeFirstResponder(responder)
            }
        }
        try Task.checkCancellation()
        try await action()
        try await Task.sleep(for: .milliseconds(100))
    }

    /// 화면이 안정되면 `before`에서 바뀐 부분을 돌려준다.
    private func changes(_ tab: Tab, _ session: Session, from before: Snapshot?) async throws -> String {
        // 클릭으로 새 탭이 열렸으면 그 탭을 읽는다.
        let current = session.currentTab ?? tab
        let (after, settled) = try await PageReader.settle(current, timeout: 6)
        guard current === tab, let before, before.mainToken == after.mainToken else {
            return (current === tab ? "" : "새 탭이 열렸습니다.\n")
                + (try report(current, after, limit: Snapshot.defaultLimit, settled: settled))
        }
        tab.lastSnapshot = after
        let changes = after.changes(from: before)
        let body = changes.isEmpty ? "(바뀐 내용 없음)" : Snapshot.fit(changes, limit: Snapshot.defaultLimit)
        return try page(tab, body, note: settled ? "바뀐 부분" : "바뀐 부분 · loading: true")
    }

    private func report(_ tab: Tab, _ snapshot: Snapshot, limit: Int, settled: Bool) throws -> String {
        tab.lastSnapshot = snapshot
        return try page(tab, Snapshot.fit(snapshot.lines, limit: limit), note: settled ? nil : "loading: true")
    }

    private func page(_ tab: Tab, _ body: String, note: String? = nil) throws -> String {
        try store.gate.checkRead(host(tab))
        // 제목, 주소, 알림창의 글도 웹페이지가 정하는 값이라 안쪽에 둔다.
        let notices = tab.notices.map { "! " + $0 + "\n" }.joined()
        tab.notices.removeAll()
        return "탭 \(tab.id)\(note.map { " · " + $0 } ?? "")\n" + fenced("""
            제목: \(tab.webView.title ?? "")
            주소: \(tab.webView.url?.absoluteString ?? "")
            \(notices)\(body)
            """)
    }

    /// 신뢰할 수 없는 웹 내용을 감싼다. 번호가 매번 달라 페이지가 울타리를 닫는 척할 수 없다.
    private func fenced(_ content: String) -> String {
        let id = String(UInt32.random(in: 0...UInt32.max), radix: 16)
        return "<page id=\"\(id)\">\n\(content)\n</page id=\"\(id)\">"
    }
}
