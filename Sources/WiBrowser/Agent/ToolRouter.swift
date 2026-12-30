import Foundation
import WiProtocol

/// 요청에 맞는 도구를 찾아 실행한다. 연결 승인, 일시정지, 기록처럼 모든 도구에 공통인 일을 맡는다.
@MainActor
final class ToolRouter {
    private let agents: Agents
    /// 일시정지했을 때 다시 시작하기를 기다리는 시간.
    var pauseWait = 45.0
    /// 한 호출에서 사용자를 기다릴 수 있는 시간. MCP 클라이언트가 먼저 포기하지 않도록 1분보다 짧다.
    private let askLimit = Duration.seconds(50)

    init(agents: Agents) { self.agents = agents }

    func handle(_ request: ToolRequest, session: Session) async -> ToolResponse {
        agents.join(session)
        session.introduce(request.client)
        session.askUntil = .now + askLimit
        let entry = session.begin(ToolCatalog.spec(request.tool)?.title ?? "알 수 없는 도구")
        do {
            let output = try await run(request, session)
            entry.finish(.done)
            record(entry, of: session)
            return ToolResponse(
                id: request.id, text: session.takeNews() + output.text, isError: false, image: output.image?.base64EncodedString())
        } catch {
            let error = session.isPaused ? Self.interrupted(session) : error
            entry.finish(.failed((error as? ToolError)?.code ?? "오류"))
            record(entry, of: session)
            return ToolResponse(id: request.id, text: session.takeNews() + "\(error)", isError: true)
        }
    }

    private func record(_ entry: Session.Entry, of session: Session) {
        let error: String? = if case .failed(let code) = entry.state { code } else { nil }
        agents.log.add(ActivityRecord(
            time: entry.start, ai: session.label, session: session.key, tool: entry.title, detail: entry.detail,
            error: error, host: session.currentTab?.page.host ?? ""))
    }

    func end(_ session: Session) { agents.leave(session) }

    private func run(_ request: ToolRequest, _ session: Session) async throws -> ToolOutput {
        let tool = ToolRegistry.tool(request.tool)
        try await waitWhilePaused(session, worksDuringHandover: tool?.worksDuringHandover == true)
        let task = Task {
            try await agents.gate.admit(session)
            guard let tool else { throw ToolError("unknown_tool", "없는 도구입니다: \(request.tool)") }
            return try await tool.run(ToolCall(agents: agents, session: session, arguments: request.args))
        }
        session.cancelRunning = { task.cancel() }
        defer { session.cancelRunning = nil }
        return try await task.value
    }

    private func waitWhilePaused(_ session: Session, worksDuringHandover: Bool) async throws {
        if session.handover != nil, !worksDuringHandover {
            throw ToolError("paused", "사용자에게 넘긴 상태입니다. ask_user를 다시 호출해 끝날 때까지 기다리세요.")
        }
        guard session.isPaused else { return }
        let end = ContinuousClock.now + .seconds(pauseWait)
        while session.isPaused {
            guard session.connected, ContinuousClock.now < end else { throw Self.interrupted(session) }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw ToolError("resumed", "사용자가 다시 시작했습니다. 그동안 페이지가 바뀌었을 수 있으니 snapshot부터 다시 하세요.")
    }

    private static func interrupted(_ session: Session) -> ToolError {
        ToolError("paused", "사용자가 멈췄습니다(\(session.pauseReason ?? "")). 방금 동작은 일부만 실행됐을 수 있습니다. 다른 방법을 찾지 말고 기다리세요.")
    }
}
