enum SnapshotTool: Tool {
    static let name = "snapshot"

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        let tab = try call.tab()
        let limit = call.arguments.flag("full") ? Snapshot.fullLimit : Snapshot.defaultLimit
        if let ref = try call.optionalRef() {
            let part = try await PageReader.snapshot(tab.page, root: ref)
            return try call.page(tab, Snapshot.fit(part.lines, limit: limit))
        }
        let (snapshot, settled) = try await PageReader.settle(tab.page, timeout: 5)
        return try call.report(tab, snapshot, limit: limit, settled: settled)
    }
}
