import AppKit
import WiProtocol

enum AskUserTool: Tool {
    static let name = "ask_user"
    static let worksDuringHandover = true

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        let session = call.session, reason = try call.required("reason")
        guard !reason.isEmpty else { throw ToolError("bad_arguments", "reason이 필요합니다.") }
        if call.arguments.integer("tab") != nil { _ = try call.tab() }
        call.note(reason)
        if session.handover == nil {
            session.handover = Session.Handover(reason: PolicyGate.oneLine(reason, 300))
            NSApp.requestUserAttention(.informationalRequest)
        }
        while session.handover?.done == nil {
            guard ContinuousClock.now < session.askUntil else {
                return ToolOutput("사용자가 아직 하고 있습니다. ask_user를 다시 호출해 계속 기다리세요.")
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        let done = session.handover?.done == true
        session.handover = nil
        guard done else { throw ToolError("denied", "사용자가 하지 않기로 했습니다. 다른 방법으로 시도하지 말고 알리세요.") }
        return ToolOutput("사용자가 마쳤습니다. snapshot으로 확인하세요.")
    }
}
