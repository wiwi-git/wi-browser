import WiProtocol

enum ScrollTool: Tool {
    static let name = "scroll"

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        let tab = try call.tab()
        let (x, y) = try step(call.arguments)
        try call.checkRead(tab)
        let result = try await PageReader.scroll(try call.optionalRef(), x: x, y: y, in: tab.page)
        let (after, settled) = try await PageReader.settle(tab.page, timeout: 4)
        tab.page.lastSnapshot = after
        let visible = after.lines.filter(\.inView)
        let note = "보이는 부분 · 위치 \(result.percent)%" + (result.moved ? "" : " · 더 움직일 수 없음")
            + (settled ? "" : " · loading: true")
        return try call.page(tab, Snapshot.fit(visible, limit: Snapshot.defaultLimit), note: note)
    }

    /// 화면 크기의 몇 배를 움직일지.
    private static func step(_ arguments: ToolArguments) throws -> (x: Double, y: Double) {
        let amount = min(max(arguments.number("amount") ?? 0.8, 0.05), 20)
        return switch arguments.string("direction") {
        case "down": (0, amount)
        case "up": (0, -amount)
        case "right": (amount, 0)
        case "left": (-amount, 0)
        default: throw ToolError("bad_arguments", "direction은 down, up, left, right 중 하나입니다.")
        }
    }
}
