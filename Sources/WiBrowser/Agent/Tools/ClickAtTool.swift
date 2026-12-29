import Foundation
import WiProtocol

enum ClickAtTool: Tool {
    static let name = "click_at"

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        let tab = try call.tab()
        guard let x = call.arguments.number("x"), let y = call.arguments.number("y") else {
            throw ToolError("bad_arguments", "x와 y가 필요합니다.")
        }
        let point = CGPoint(x: x, y: y)
        try call.checkPoint(point, in: tab)
        let hit = try await PageReader.intent(at: point, in: tab.page)
        // 역할이 없는 자리의 이름은 페이지의 글이라 기록에 남기지 않는다.
        call.note(hit.role.isEmpty || hit.name.isEmpty ? "(\(Int(x)), \(Int(y)))" : "\"\(hit.name)\"")
        if hit.tag == "select" { throw ToolError("use_select", "드롭다운은 snapshot의 ref와 select로 고르세요.") }
        let permit = try await call.authorize(tab) { try await PageReader.intent(at: point, in: tab.page) }
        return try await call.act(on: tab) { try await call.press(at: point, with: permit) }
    }
}
