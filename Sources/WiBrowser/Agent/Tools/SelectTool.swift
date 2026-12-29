enum SelectTool: Tool {
    static let name = "select"

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        let tab = try call.tab(), option = try call.required("option"), ref = try call.ref()
        call.note("\"\(option)\"")
        let host = try await PageReader.host(of: ref, in: tab.page)
        let permit = try await call.authorize(tab) { Intent(tag: "select", host: host) }
        return try await call.act(on: tab) {
            if let (point, spot) = try? await PageReader.locate(ref, in: tab.page) {
                await call.pointCursor(in: tab, at: point, box: spot.box?.rect)
            }
            try Task.checkCancellation()
            try await PageReader.select(option, ref, in: tab.page, with: permit)
        }
    }
}
