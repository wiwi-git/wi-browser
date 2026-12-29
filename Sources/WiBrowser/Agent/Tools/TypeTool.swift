import WiProtocol

enum TypeTool: Tool {
    static let name = "type"

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        let tab = try call.tab(), ref = try call.ref()
        let text = try call.required("text")
        let (_, spot) = try await PageReader.locate(ref, in: tab.page)
        call.note("\"\(spot.name ?? "")\" (\(text.count)자)")
        try PolicyGate.checkTyping(secret: spot.secret == true)
        guard spot.editable == true, spot.disabled != true else {
            throw ToolError("not_editable", "글을 입력할 수 있는 칸이 아닙니다.")
        }
        let permit = try await call.authorize(tab) { try await PageReader.intent(of: ref, in: tab.page) }
        let before = tab.page.lastSnapshot
        try await call.perform(on: tab) {
            try await call.focus(ref, with: permit)
            try InputDriver.insert(text, replacing: !call.arguments.flag("append"), with: permit)
        }
        if call.arguments.flag("submit") {
            try await Task.sleep(for: .milliseconds(100))
            try await call.pressKey("Enter", in: tab)
        }
        return try await call.changes(in: tab, since: before)
    }
}
