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
        for tab in tabs(of: session) where tab.isGiven { store.reopen(tab, rules: nil) }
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

    // MARK: 사용자의 탭 넘기기

    /// 개인 프로필로 연 보통 웹페이지만 넘길 수 있다.
    func canGive(_ tab: Tab) -> Bool {
        tab.rules.belongsToUser && tab.profile == .personal && !tab.usesExtensionConfiguration && !tab.page.isUnsafe && tab.loadError == nil
            && tab.url?.recordable?.host()?.isEmpty == false && gate.permissions.level(tab.url?.host() ?? "") != .block
    }

    /// 사용자가 자기 탭을 AI에게 맡긴다. 로그인 상태는 그대로이고, AI는 그 사이트 안에서만 움직인다.
    @discardableResult
    func give(_ tab: Tab, to session: Session) -> Tab? {
        guard session.connected, canGive(tab), let host = tab.url?.host() else { return nil }
        let site = SitePermissions.normalize(host)
        let given = store.reopen(tab, rules: AITabRules(session: session, agents: self, givenSite: site))
        // 하던 일의 탭을 바꾸면 AI가 번호를 엉뚱한 페이지에 쓴다. 쓰던 탭이 없을 때만 고른다.
        if session.currentTab == nil { session.currentTab = given }
        session.tell("사용자가 탭 \(given.id)(\(site))을 넘겨줬습니다. tab에 \(given.id)를 주고 snapshot부터 하세요. 사용자의 로그인이 담긴 탭이라 이 사이트 안에서만 이동할 수 있습니다.")
        return given
    }

    @discardableResult
    func takeBack(_ tab: Tab) -> Tab {
        guard let session = tab.owner, tab.isGiven else { return tab }
        // 그 탭에서 하던 일이 되찾은 뒤까지 이어지지 않게 한다.
        if session.currentTab === tab, session.cancelRunning != nil { pause(session, "사용자가 탭을 되찾음") }
        session.tell("탭 \(tab.id)은 사용자에게 돌아갔습니다.")
        return store.reopen(tab, rules: nil)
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
