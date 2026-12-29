enum HoverTool: Tool {
    static let name = "hover"

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        let tab = try call.tab(), ref = try call.ref()
        let (_, spot) = try await PageReader.locate(ref, in: tab.page)
        call.note("\"\(spot.name ?? "")\"")
        let permit = try await call.authorize(tab, .point) { try await PageReader.intent(of: ref, in: tab.page) }
        return try await call.act(on: tab) {
            let (point, spot) = try await PageReader.locate(ref, in: tab.page)
            await call.pointCursor(in: tab, at: point, box: spot.box?.rect)
            try Task.checkCancellation()
            try InputDriver.hover(at: point, with: permit)
        }
    }
}
