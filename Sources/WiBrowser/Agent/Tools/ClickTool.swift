import WiProtocol

enum ClickTool: Tool {
    static let name = "click"

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        let tab = try call.tab(), ref = try call.ref()
        let (_, spot) = try await PageReader.locate(ref, in: tab.page)
        call.note("\"\(spot.name ?? "")\"")
        let isRight = call.arguments.string("button") == "right"
        if spot.disabled == true { throw ToolError("disabled", "지금은 누를 수 없는 요소입니다.") }
        if spot.tag == "select" { throw ToolError("use_select", "드롭다운은 select로 고르세요.") }
        let permit = try await call.authorize(tab, isRight ? .hover : .click) { try await PageReader.intent(of: ref, in: tab.page) }
        return try await call.act(on: tab) {
            if isRight { return try await call.rightPress(ref, with: permit) }
            try await call.press(ref, count: call.arguments.flag("double") ? 2 : 1, with: permit)
        }
    }
}
