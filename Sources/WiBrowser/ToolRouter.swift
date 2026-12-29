import AppKit
import WiProtocol

@MainActor
final class ToolRouter {
    private let store: TabStore
    init(store: TabStore) { self.store = store }

    func handle(_ request: ToolRequest, session: Session) async -> ToolResponse {
        do {
            let text = try await run(request.tool, request.args, session)
            return ToolResponse(id: request.id, text: text, isError: false)
        } catch {
            return ToolResponse(id: request.id, text: "\(error)", isError: true)
        }
    }

    private func run(_ tool: String, _ args: ToolArguments, _ session: Session) async throws -> String {
        switch tool {
        case "navigate":
            let url = try PolicyGate.checkedURL(args.url)
            let tab: Tab
            if args.newTab == true || (args.tab == nil && session.currentTab == nil) {
                tab = store.open(url, profile: .ai, owner: session, select: false)
            } else {
                tab = try self.tab(args, session)
                tab.loadError = nil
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
            if spot.tag == "select" { throw ToolError("unsupported", "드롭다운 선택은 아직 지원하지 않습니다.") }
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
                    try InputDriver.pressReturn(in: tab.webView)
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
        // 클릭으로 새 탭이 열렸으면 그 탭을 읽는다.
        let current = session.currentTab ?? tab
        let (after, settled) = try await PageReader.settle(current, timeout: 6)
        // 사용자가 쓰던 입력 위치를 AI 탭이 가져갔으면 돌려놓는다.
        if store.selected !== tab, let responder, window?.firstResponder === tab.webView {
            window?.makeFirstResponder(responder)
        }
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
