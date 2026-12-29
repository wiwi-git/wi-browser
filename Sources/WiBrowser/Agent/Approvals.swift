import AppKit
import Observation

/// AI가 하려는 일을 사용자에게 묻는다. 답은 앱 화면에서만 받는다.
@MainActor @Observable
final class Approvals {
    enum Answer { case allow, always, deny, none }
    struct Request: Identifiable {
        let id: Int
        let title: String
        let detail: String
        /// 기억해 둘 수 있는 허용이면 "이번 연결만"과 "항상 허용"을 고르게 한다.
        let canRemember: Bool
        let session: Session?
    }
    private(set) var pending: [Request] = []
    @ObservationIgnored private(set) var lastAnswer = Date.distantPast
    @ObservationIgnored private var waiting: [Int: CheckedContinuation<Answer, Never>] = [:]
    @ObservationIgnored private var nextID = 1

    /// 시간 안에 답이 없으면 `none`. MCP 클라이언트가 먼저 포기하지 않도록 1분보다 짧게 둔다.
    func ask(
        _ title: String, detail: String, session: Session? = nil, canRemember: Bool = false, timeout: Double = 50
    ) async -> Answer {
        let id = nextID
        nextID += 1
        pending.append(Request(id: id, title: title, detail: detail, canRemember: canRemember, session: session))
        NSApp.requestUserAttention(.informationalRequest)
        let expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            if !Task.isCancelled { self?.answer(id, .none) }
        }
        defer { expiry.cancel() }
        return await withCheckedContinuation { waiting[id] = $0 }
    }

    func answer(_ id: Int, _ answer: Answer) {
        pending.removeAll { $0.id == id }
        lastAnswer = .now
        waiting.removeValue(forKey: id)?.resume(returning: answer)
    }

    func cancel(_ session: Session) {
        for request in pending where request.session === session { answer(request.id, .none) }
    }
}
