import WiProtocol

enum PressTool: Tool {
    static let name = "press"

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        let tab = try call.tab(), key = try call.required("key")
        _ = try InputDriver.parseKey(key)
        call.note(key)
        let before = tab.page.lastSnapshot
        if let ref = try call.optionalRef() { try await choose(ref, in: tab, call) }
        try await call.pressKey(key, in: tab)
        return try await call.changes(in: tab, since: before)
    }

    private static func choose(_ ref: ElementRef, in tab: Tab, _ call: ToolCall) async throws {
        if try await PageReader.hasFocus(ref, in: tab.page) { return }
        guard try await PageReader.locate(ref, in: tab.page).spot.editable == true else {
            throw ToolError("no_focus", "글을 쓰는 칸만 ref로 선택할 수 있습니다. ref 없이 누르거나 click을 쓰세요.")
        }
        let permit = try await call.authorize(tab) { try await PageReader.intent(of: ref, in: tab.page) }
        try await call.perform(on: tab) { try await call.focus(ref, with: permit) }
    }
}
