import Foundation

/// 도구 결과를 AI가 읽을 글로 만든다.
extension ToolCall {
    /// 화면이 안정되면 `before`에서 바뀐 부분을 돌려준다.
    func changes(in tab: Tab, since before: Snapshot?) async throws -> ToolOutput {
        // 클릭으로 새 탭이 열렸으면 그 탭을 읽는다.
        let current = session.currentTab ?? tab
        let (after, settled) = try await PageReader.settle(current.page, timeout: 6)
        guard current === tab, let before, before.mainToken == after.mainToken else {
            var output = try report(current, after, settled: settled)
            if current !== tab { output.text = "새 탭이 열렸습니다.\n" + output.text }
            return output
        }
        tab.page.lastSnapshot = after
        let changes = after.changes(from: before)
        let body = changes.isEmpty ? "(바뀐 내용 없음)" : Snapshot.fit(changes, limit: Snapshot.defaultLimit)
        return try page(tab, body, note: settled ? "바뀐 부분" : "바뀐 부분 · loading: true")
    }

    /// 페이지 전체를 돌려주고, 다음 비교의 기준으로 삼는다.
    func report(
        _ tab: Tab, _ snapshot: Snapshot, limit: Int = Snapshot.defaultLimit, settled: Bool
    ) throws -> ToolOutput {
        tab.page.lastSnapshot = snapshot
        return try page(tab, Snapshot.fit(snapshot.lines, limit: limit), note: settled ? nil : "loading: true")
    }

    func page(_ tab: Tab, _ body: String, note: String? = nil) throws -> ToolOutput {
        try checkRead(tab)
        // 제목, 주소, 알림창의 글도 웹페이지가 정하는 값이라 안쪽에 둔다.
        let notices = (tab.ai?.notices ?? []).map { "! " + $0 + "\n" }.joined()
        tab.ai?.notices.removeAll()
        return ToolOutput("탭 \(tab.id)\(note.map { " · " + $0 } ?? "")\n" + Self.fenced("""
            제목: \(tab.webView.title ?? "")
            주소: \(tab.webView.url?.absoluteString ?? "")
            \(notices)\(body)
            """))
    }

    /// 신뢰할 수 없는 웹 내용을 감싼다. 번호가 매번 달라 페이지가 울타리를 닫는 척할 수 없다.
    static func fenced(_ content: String) -> String {
        let id = String(UInt32.random(in: 0...UInt32.max), radix: 16)
        return "<page id=\"\(id)\">\n\(content)\n</page id=\"\(id)\">"
    }
}
