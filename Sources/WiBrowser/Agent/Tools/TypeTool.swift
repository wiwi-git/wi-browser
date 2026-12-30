import WiProtocol

enum TypeTool: Tool {
    static let name = "type"

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        let tab = try call.tab(), ref = try call.ref()
        let text = try call.required("text")
        let (spot, takesKeys) = try await PageReader.field(ref, in: tab.page)
        call.note("\"\(spot.name ?? "")\" (\(text.count)자)")
        try PolicyGate.checkTyping(secret: spot.secret == true)
        try call.checkWritable(spot)
        let before = tab.page.lastSnapshot
        if takesKeys {
            try await call.writeFocused(text, into: ref, append: call.arguments.flag("append"), in: tab)
        } else {
            try await call.write(text, into: ref, append: call.arguments.flag("append"), in: tab)
        }
        if call.arguments.flag("submit") {
            try await Task.sleep(for: .milliseconds(100))
            try await call.pressKey("Enter", in: tab)
        }
        return try await call.changes(in: tab, since: before)
    }
}
