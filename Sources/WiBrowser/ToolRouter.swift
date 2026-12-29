import AppKit
import WiProtocol

@MainActor
final class ToolRouter {
    private let store: TabStore
    init(store: TabStore) { self.store = store }

    func handle(_ request: ToolRequest, session: Session) async -> ToolResponse {
        do {
            let output = try await run(request.tool, request.args, session)
            return ToolResponse(
                id: request.id, text: output.text, isError: false, image: output.image?.base64EncodedString())
        } catch {
            return ToolResponse(id: request.id, text: "\(error)", isError: true)
        }
    }

    private func run(
        _ tool: String, _ args: ToolArguments, _ session: Session
    ) async throws -> (text: String, image: Data?) {
        if tool == "screenshot" {
            let tab = try tab(args, session)
            var area: CGRect?
            if let ref = args.ref { area = try await PageReader.rect(try parse(ref), in: tab) }
            let shot = try await Screenshot.take(tab, of: area)
            let size = "\(Int(shot.size.width))x\(Int(shot.size.height))"
            return ("탭 \(tab.id) · \(size)\(area == nil ? "" : " (요소만 찍음. 좌표는 click_at에 쓸 수 없음)")", shot.data)
        }
        return (try await text(tool, args, session), nil)
    }

    private func text(_ tool: String, _ args: ToolArguments, _ session: Session) async throws -> String {
        switch tool {
        case "navigate":
            let url = try PolicyGate.checkedURL(args.url)
            let tab: Tab
            if args.newTab == true || (args.tab == nil && session.currentTab == nil) {
                tab = store.open(url, profile: .ai, owner: session, select: false)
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
            return report(tab, snapshot, limit: Snapshot.defaultLimit, settled: settled)

        case "snapshot":
            let tab = try tab(args, session)
            let limit = args.full == true ? Snapshot.fullLimit : Snapshot.defaultLimit
            if let ref = args.ref {
                let part = try await PageReader.snapshot(tab, root: try parse(ref))
                return page(tab, Snapshot.fit(part.lines, limit: limit))
            }
            let (snapshot, settled) = try await PageReader.settle(tab, timeout: 5)
            return report(tab, snapshot, limit: limit, settled: settled)

        case "click":
            let tab = try tab(args, session)
            let (point, spot) = try await PageReader.locate(try parse(args.ref), in: tab)
            if spot.disabled == true { throw ToolError("disabled", "지금은 누를 수 없는 요소입니다.") }
            if spot.tag == "select" { throw ToolError("use_select", "드롭다운은 select로 고르세요.") }
            return try await act(on: tab, session) {
                try await InputDriver.click(at: point, in: tab.webView, count: args.double == true ? 2 : 1)
            }

        case "type":
            let tab = try tab(args, session)
            let ref = try parse(args.ref)
            guard let text = args.text else { throw ToolError("bad_arguments", "text가 필요합니다.") }
            let (point, spot) = try await PageReader.locate(ref, in: tab)
            try PolicyGate.checkTyping(secret: spot.secret == true)
            guard spot.editable == true, spot.disabled != true else {
                throw ToolError("not_editable", "글을 입력할 수 있는 칸이 아닙니다.")
            }
            return try await act(on: tab, session) {
                try await InputDriver.click(at: point, in: tab.webView)
                var focused = false
                for _ in 0..<20 where !focused {
                    try await Task.sleep(for: .milliseconds(50))
                    focused = try await PageReader.hasFocus(ref, in: tab)
                }
                guard focused else { throw ToolError("no_focus", "입력칸이 선택되지 않았습니다. snapshot을 다시 확인하세요.") }
                try InputDriver.insert(text, replacing: args.append != true, in: tab.webView)
                if args.submit == true {
                    try await Task.sleep(for: .milliseconds(150))
                    try InputDriver.press("Enter", in: tab.webView)
                }
            }

        case "read_text":
            let tab = try tab(args, session)
            _ = try await PageReader.settle(tab, timeout: 5)
            let text = try await PageReader.text(tab)
            let start = min(max(args.offset ?? 0, 0), text.count)
            let part = text.dropFirst(start).prefix(Snapshot.defaultLimit)
            let end = start + part.count
            let more = end < text.count ? "\n(전체 \(text.count)자 중 \(start)–\(end). 이어 읽기: offset \(end))" : ""
            return page(tab, part + more)

        case "select":
            let tab = try tab(args, session)
            guard let option = args.option else { throw ToolError("bad_arguments", "option이 필요합니다.") }
            let ref = try parse(args.ref)
            return try await act(on: tab, session) { try await PageReader.select(option, ref, in: tab) }

        case "press":
            let tab = try tab(args, session)
            guard let key = args.key else { throw ToolError("bad_arguments", "key가 필요합니다.") }
            _ = try InputDriver.parseKey(key)
            let ref = try args.ref.map(parse)
            return try await act(on: tab, session) {
                if let ref, !(try await PageReader.hasFocus(ref, in: tab)) {
                    let (point, spot) = try await PageReader.locate(ref, in: tab)
                    guard spot.editable == true else {
                        throw ToolError("no_focus", "글을 쓰는 칸만 ref로 선택할 수 있습니다. ref 없이 누르거나 click을 쓰세요.")
                    }
                    try await InputDriver.click(at: point, in: tab.webView)
                    try await Task.sleep(for: .milliseconds(150))
                }
                try InputDriver.press(key, in: tab.webView)
            }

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
            return page(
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
            guard tab.webView.bounds.contains(CGPoint(x: x * tab.webView.pageZoom, y: y * tab.webView.pageZoom)) else {
                throw ToolError("bad_arguments", "화면 밖의 좌표입니다. screenshot으로 다시 확인하세요.")
            }
            let hit = try await PageReader.control(at: point, in: tab)
            if hit.tag == "select" { throw ToolError("use_select", "드롭다운은 snapshot의 ref와 select로 고르세요.") }
            return try await act(on: tab, session) { try await InputDriver.click(at: point, in: tab.webView) }

        case "upload":
            let tab = try tab(args, session)
            let ref = try parse(args.ref)
            let file = try PolicyGate.checkedFile(args.path)
            let host = try await PageReader.host(of: ref, in: tab)
            // 누를 수 없는 요소면 사용자에게 묻기 전에 알린다.
            _ = try await PageReader.locate(ref, in: tab)
            let size = ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file)
            guard await store.approvals.ask(
                "AI \(session.id)이(가) \(host)에 파일을 올리려고 합니다", detail: "\(file.url.path) (\(size))")
            else { throw ToolError("denied", "사용자가 파일 업로드를 허용하지 않았습니다. 다른 방법으로 시도하지 마세요.") }
            let (point, _) = try await PageReader.locate(ref, in: tab)
            tab.approvedUpload = (file.url, host)
            defer { tab.approvedUpload = nil }
            return try await act(on: tab, session) {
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
                "탭 \($0.id)\($0 === session.currentTab ? " (현재)" : "") · \($0.label) · \($0.url?.absoluteString ?? "")"
            }.joined(separator: "\n"))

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

    private func act(on tab: Tab, _ session: Session, _ action: () async throws -> Void) async throws -> String {
        let before = tab.lastSnapshot
        let window = tab.webView.window
        let responder = window?.firstResponder
        try await action()
        try await Task.sleep(for: .milliseconds(100))
        defer {
            // 사용자가 쓰던 입력 위치를 AI 탭이 가져갔으면 돌려놓는다.
            if store.selected !== tab, let responder, window?.firstResponder === tab.webView {
                window?.makeFirstResponder(responder)
            }
        }
        return try await changes(tab, session, from: before)
    }

    /// 화면이 안정되면 `before`에서 바뀐 부분을 돌려준다.
    private func changes(_ tab: Tab, _ session: Session, from before: Snapshot?) async throws -> String {
        // 클릭으로 새 탭이 열렸으면 그 탭을 읽는다.
        let current = session.currentTab ?? tab
        let (after, settled) = try await PageReader.settle(current, timeout: 6)
        guard current === tab, let before, before.mainToken == after.mainToken else {
            return (current === tab ? "" : "새 탭이 열렸습니다.\n")
                + report(current, after, limit: Snapshot.defaultLimit, settled: settled)
        }
        tab.lastSnapshot = after
        let changes = after.changes(from: before)
        let body = changes.isEmpty ? "(바뀐 내용 없음)" : Snapshot.fit(changes, limit: Snapshot.defaultLimit)
        return page(tab, body, note: settled ? "바뀐 부분" : "바뀐 부분 · loading: true")
    }

    private func report(_ tab: Tab, _ snapshot: Snapshot, limit: Int, settled: Bool) -> String {
        tab.lastSnapshot = snapshot
        return page(tab, Snapshot.fit(snapshot.lines, limit: limit), note: settled ? nil : "loading: true")
    }

    private func page(_ tab: Tab, _ body: String, note: String? = nil) -> String {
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
