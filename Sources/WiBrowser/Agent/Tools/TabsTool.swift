import WiProtocol

enum TabsTool: Tool {
    static let name = "tabs"

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        switch call.arguments.string("action") {
        case "list": break
        case "close":
            let tab = try call.tab()
            // 사용자가 보던 탭은 닫지 않고 돌려준다.
            if tab.isGiven, tab.ai?.isPopup == false { call.agents.takeBack(tab) } else { call.store.close(tab) }
        default: throw ToolError("bad_arguments", "action은 list 또는 close입니다.")
        }
        let mine = call.agents.tabs(of: call.session)
        if mine.isEmpty { return ToolOutput("열린 탭이 없습니다.") }
        return ToolOutput(ToolCall.fenced(mine.map { line(for: $0, call) }.joined(separator: "\n")))
    }

    private static func line(for tab: Tab, _ call: ToolCall) -> String {
        let blocked = call.gate.permissions.level(tab.url?.host() ?? "") == .block
        return "탭 \(tab.id)\(tab === call.session.currentTab ? " (현재)" : "")\(tab.isGiven ? " (사용자가 넘겨줌)" : "") · "
            + (blocked ? "차단한 사이트" : "\(tab.label) · \(tab.url?.absoluteString ?? "")")
    }
}
