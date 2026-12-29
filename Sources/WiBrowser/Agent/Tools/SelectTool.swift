enum SelectTool: Tool {
    static let name = "select"

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        let tab = try call.tab(), option = try call.required("option"), ref = try call.ref()
        call.note("\"\(option)\"")
        let before = tab.page.lastSnapshot
        try await call.choose(option, from: ref, in: tab)
        return try await call.changes(in: tab, since: before)
    }
}
