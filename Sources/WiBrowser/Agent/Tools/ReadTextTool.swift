enum ReadTextTool: Tool {
    static let name = "read_text"

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        let tab = try call.tab()
        _ = try await PageReader.settle(tab.page, timeout: 5)
        let text = try await PageReader.text(tab.page)
        let start = min(max(call.arguments.integer("offset") ?? 0, 0), text.count)
        let part = text.dropFirst(start).prefix(Snapshot.defaultLimit)
        let end = start + part.count
        let more = end < text.count ? "\n(전체 \(text.count)자 중 \(start)–\(end). 이어 읽기: offset \(end))" : ""
        return try call.page(tab, part + more)
    }
}
