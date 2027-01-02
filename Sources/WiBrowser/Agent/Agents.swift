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
    @ObservationIgnored let userFocus = UserFocus()
    /// 넘긴 탭이 다른 사이트로 가려다 막혔다.
    @ObservationIgnored var didStayOnSite: (Session, _ host: String) -> Void = { _, _ in }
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
        for tab in tabs(of: session) where tab.rules.isUsersTab { store.returnToUser(tab) }
        // 넘긴 탭 없이 남은 창도 사용자의 로그인을 쓴다.
        store.close(tabs(of: session).filter(\.isGiven), remembers: false)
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
        tab.store != nil && tab.rules.belongsToUser && tab.profile == .personal && !tab.usesExtensionConfiguration && !tab.page.isUnsafe && tab.loadError == nil
            && tab.url?.recordable?.host()?.isEmpty == false && gate.permissions.level(tab.url?.host() ?? "") != .block
    }

    /// 사용자가 자기 탭을 AI에게 맡긴다. 로그인 상태는 그대로이고, AI는 그 사이트 안에서만 움직인다.
    @discardableResult
    func give(_ tab: Tab, to session: Session) -> Tab? {
        guard session.connected, canGive(tab), let host = tab.url?.host() else { return nil }
        // AI의 탭은 모두 첫 창에 있다.
        if let other = tab.store, other !== store, !other.move([tab], to: store) { return nil }
        let site = SitePermissions.normalize(host)
        // 전에 그 사이트의 조작을 거절했어도 이번에 넘기며 허락한 것이 앞선다.
        gate.forgetRefusal(of: site, for: session)
        let given = store.lend(tab, rules: AITabRules(session: session, agents: self, loan: .init(site: site)))
        // 하던 일의 탭을 바꾸면 AI가 번호를 엉뚱한 페이지에 쓴다. 쓰던 탭이 없을 때만 고른다.
        if session.currentTab == nil { session.currentTab = given }
        session.tell("사용자가 탭 \(given.id)(\(site))을 넘겨줬습니다. tab에 \(given.id)를 주고 snapshot부터 하세요. 사용자의 로그인이 담긴 탭이라 이 사이트 안에서만 이동할 수 있습니다.")
        return given
    }

    /// 사용자가 되찾는다. 넘긴 탭과 고른 탭은 돌아오고, 그 탭이 띄운 다른 창은 닫는다.
    @discardableResult
    func takeBack(_ tab: Tab) -> Tab {
        guard let session = tab.owner, let loan = tab.ai?.loan else { return tab }
        // 하던 일이 되찾은 뒤까지 이어지지 않게 한다. 사용자에게 부탁하고 기다리는 중이면 그대로 답을 기다린다.
        if session.currentTab?.ai?.loan === loan, session.cancelRunning != nil, session.handover == nil {
            pause(session, "사용자가 탭을 되찾음")
        }
        let original = tabs(of: session).first { $0.ai?.loan === loan && $0.rules.isUsersTab }
        // 띄운 창에서 되찾았으면 그 창도 함께 돌아온다.
        let returning = original.map { $0 === tab ? [tab] : [tab, $0] } ?? [tab]
        let returned = returning.map {
            session.tell("탭 \($0.id)은 사용자에게 돌아갔습니다.")
            return store.returnToUser($0)
        }
        return returned[0]
    }

    /// AI나 페이지가 닫는다. 사용자가 보던 탭은 닫지 않고 돌려준다. 사용자가 되찾은 것이 아니므로 AI를 멈추지 않는다.
    func closeForAI(_ tab: Tab) {
        guard tab.rules.isUsersTab, let session = tab.owner else { return store.close(tab, remembers: false) }
        session.tell("탭 \(tab.id)은 사용자에게 돌아갔습니다.")
        store.returnToUser(tab)
    }

    /// 사용자가 이 AI의 탭을 모두 닫는다. 넘긴 탭은 되찾는다.
    func closeAll(of session: Session) {
        for tab in tabs(of: session) where tab.rules.isUsersTab { takeBack(tab) }
        store.close(tabs(of: session))
    }

    func closePopups(of loan: AITabRules.Loan) {
        store.close(store.tabs.filter { $0.ai?.loan === loan && $0.ai?.isPopup == true }, remembers: false)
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
