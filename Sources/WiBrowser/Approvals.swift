import AppKit
import Observation

/// AI가 하려는 일을 사용자에게 묻는다. 답은 앱 화면에서만 받고, 한 번에 한 동작만 허용한다.
@MainActor @Observable
final class Approvals {
    struct Request: Identifiable {
        let id: Int
        let title: String
        let detail: String
    }
    private(set) var pending: [Request] = []
    @ObservationIgnored private var waiting: [Int: CheckedContinuation<Bool, Never>] = [:]
    @ObservationIgnored private var nextID = 1

    /// 시간 안에 답이 없으면 거절로 본다. MCP 클라이언트가 먼저 포기하지 않도록 1분보다 짧게 둔다.
    func ask(_ title: String, detail: String, timeout: Double = 50) async -> Bool {
        let id = nextID
        nextID += 1
        pending.append(Request(id: id, title: title, detail: detail))
        NSApp.requestUserAttention(.informationalRequest)
        let expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            if !Task.isCancelled { self?.answer(id, false) }
        }
        defer { expiry.cancel() }
        return await withCheckedContinuation { waiting[id] = $0 }
    }

    func answer(_ id: Int, _ allowed: Bool) {
        pending.removeAll { $0.id == id }
        waiting.removeValue(forKey: id)?.resume(returning: allowed)
    }
}
