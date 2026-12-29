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
        try check(point, in: tab)
        let hit = try await PageReader.intent(at: point, in: tab.page)
        call.note(hit.name.isEmpty ? "(\(Int(x)), \(Int(y)))" : "\"\(hit.name)\"")
        if hit.tag == "select" { throw ToolError("use_select", "드롭다운은 snapshot의 ref와 select로 고르세요.") }
        let permit = try await call.authorize(tab) { try await PageReader.intent(at: point, in: tab.page) }
        return try await call.act(on: tab) { try await call.press(at: point, box: nil, with: permit) }
    }

    /// 그림을 찍은 때와 같은 화면의 안쪽인지 본다.
    private static func check(_ point: CGPoint, in tab: Tab) throws {
        let size = tab.page.viewport
        guard CGRect(origin: .zero, size: size).contains(point) else {
            throw ToolError("bad_arguments", "화면 밖의 좌표입니다. screenshot으로 다시 확인하세요.")
        }
        if let shot = tab.page.shotSize, shot != CGSize(width: size.width.rounded(), height: size.height.rounded()) {
            throw ToolError("stale_ref", "그림을 찍은 뒤 창 크기가 바뀌었습니다. screenshot을 다시 찍으세요.")
        }
    }
}
