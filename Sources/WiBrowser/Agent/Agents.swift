import Foundation
import Observation

/// 연결된 AI들과, 그들이 쓰는 탭과 권한.
@MainActor @Observable
final class Agents {
    let store: TabStore
    let gate: PolicyGate
    @ObservationIgnored let log: ActivityLog
    var approvals: Approvals { gate.approvals }
    private(set) var sessions: [Session] = []
    /// 검증용: AI가 연 탭을 바로 앞에 보인다.
    @ObservationIgnored var followsAI = false

    init(store: TabStore) {
        self.store = store
        gate = PolicyGate(approvals: Approvals(), permissions: SitePermissions(paths: store.paths))
        log = ActivityLog(folder: store.paths.activity)
    }

    func join(_ session: Session) {
        if !sessions.contains(where: { $0 === session }) { sessions.append(session) }
    }

    func leave(_ session: Session) {
        session.connected = false
        session.handover = nil
        session.cancelRunning?()
        approvals.cancel(session)
        dropFinishedSessions()
    }

    /// 연결이 끝났어도 탭이 남아 있으면 기록을 볼 수 있게 둔다.
    func dropFinishedSessions() {
        sessions.removeAll { !$0.connected && tabs(of: $0).isEmpty }
    }

    func pause(_ session: Session, _ reason: String) {
        session.pause(reason)
        approvals.cancel(session)
    }

    func tabs(of session: Session) -> [Tab] { store.tabs.filter { $0.owner === session } }

    @discardableResult
    func open(_ url: URL?, for session: Session) -> Tab {
        store.open(url, profile: .ai, rules: AITabRules(session: session, agents: self), select: followsAI)
    }

    func setPermission(_ host: String, _ level: SitePermissions.Level?) {
        gate.permissions.set(host, level)
        // 이미 열린 페이지에 들어 있는 차단된 프레임을 걷어낸다.
        for tab in store.tabs where tab.owner != nil {
            let isBlocked = tab.page.frames.values.contains { gate.permissions.level($0.securityOrigin.host) == .block }
            if isBlocked { tab.webView.reload() }
        }
    }
}
