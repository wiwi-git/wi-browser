import WebKit

/// AI가 쓰는 탭. 창을 띄우지 않고 막거나, 사용자의 승인을 받는다. 처리한 일은 다음 도구 결과에 싣는다.
final class AITabRules: TabRules {
    let session: Session
    /// 사용자가 넘겨준 일 하나. 넘긴 탭과 그 탭이 띄운 창이 함께 갖는다.
    final class Loan {
        /// 내 로그인 상태가 담긴 탭이라 AI는 이 사이트 안에서만 움직인다.
        let site: String
        init(site: String) { self.site = site }
    }
    let loan: Loan?
    /// 사용자가 넘겨준 탭이 띄운 창. 사용자가 보던 탭은 아니다.
    let isPopup: Bool
    private weak var agents: Agents?
    /// 앱이 대신 처리한 일. 도구 결과에 실으면 비운다.
    var notices: [String] = []
    /// 사용자가 승인한 업로드. 승인한 도메인이 파일을 요청할 때 한 번만 넘긴다.
    var approvedUpload: (file: URL, host: String)?
    /// 마지막으로 위험 동작을 승인받은 시각. 그 동작이 띄운 확인창만 사용자에게 다시 묻는다.
    var lastApproval: Date?
    private var cursor: AICursor?
    private var askingDownloads = 0
    private var startingDownloads = 0
    /// 허용했지만 WebKit이 아직 시작하지 않은 다운로드. 그사이 다른 곳으로 이동하면 시작하지 않으므로 오래 기다리지 않는다.
    private var allowedDownloads: [Date] = []
    /// 승인이나 서버의 응답을 기다리는 다운로드의 수. 탭을 닫으면 함께 사라진다.
    var waitingDownloads: Int { askingDownloads + startingDownloads + allowedDownloads.count { Date.now.timeIntervalSince($0) < 5 } }

    init(session: Session, agents: Agents, loan: Loan? = nil, isPopup: Bool = false) {
        self.session = session
        self.loan = loan
        self.isPopup = isPopup
        self.agents = agents
    }

    let belongsToUser = false
    var isUsersTab: Bool { loan != nil && !isPopup }
    var order: Int { session.id }
    let usesCertificateExceptions = false
    let opensLinksInNewTab = false
    let allowsExtensionPages = false
    let mediaPermission = WKPermissionDecision.deny

    /// 넘겨받은 사이트인지. 넘겨받은 탭이 아니면 어디든 갈 수 있다.
    /// 하위 도메인은 메일이나 결제, 또는 남의 사이트일 수 있어 다른 사이트로 본다. 앞의 www만 같은 것으로 친다.
    func staysOnSite(_ url: URL) -> Bool {
        guard let loan, let host = url.host(), !host.isEmpty else { return true }
        func bare(_ host: String) -> Substring { host.hasPrefix("www.") ? host.dropFirst(4) : host[...] }
        return bare(SitePermissions.normalize(host)) == bare(loan.site)
    }

    func allows(_ url: URL, isPage: Bool) -> Bool {
        let host = url.host() ?? ""
        if isPage, !staysOnSite(url) {
            // 뒤로 가기로도 오므로 사용자가 전에 본 사이트의 이름은 적지 않는다.
            notices.append("사용자가 넘겨준 탭이라 \(loan?.site ?? "") 밖으로 나가지 않았습니다. 다른 사이트는 navigate의 new_tab으로 여세요.")
            agents?.didStayOnSite(session, host)
            return false
        }
        guard agents?.gate.permissions.level(host) == .block else { return true }
        notices.append("사용자가 차단한 사이트라 열지 않았습니다: \(host)")
        return false
    }

    func allowsResubmission() -> Bool {
        notices.append("이미 보낸 양식을 다시 보내게 되어 이동하지 않았습니다. 필요하면 navigate로 여세요.")
        return false
    }

    func openExternally(_ url: URL, clicked: Bool) {
        notices.append("다른 앱을 여는 주소를 막았습니다: \(url.scheme?.lowercased() ?? "")")
    }

    /// 도구 결과는 답을 기다리지 않고, 답은 다음 결과에 실린다.
    func allowsDownload(_ name: String, from host: String) async -> Bool {
        guard let agents, !session.isPaused else { return false }
        var name = PolicyGate.oneLine(name, 80)
        if ["", "/"].contains(name) { name = "이름을 알 수 없는 파일" }
        askingDownloads += 1
        defer { askingDownloads -= 1 }
        notices.append("다운로드는 사용자의 승인을 기다리는 중입니다: \(name)")
        let answer = await agents.approvals.ask(
            "\(session.label)이(가) \(host.isEmpty ? "이 페이지" : host)에서 파일을 받으려고 합니다", detail: name, session: session)
        notices.append(answer == .allow ? "사용자가 다운로드를 허용했습니다. downloads로 기다리세요: \(name)" : "사용자가 다운로드를 허용하지 않았습니다: \(name)")
        if answer == .allow { allowedDownloads.append(.now) } else { session.missed(download: "\(answer == .deny ? "사용자가 거절함" : "사용자가 답하지 않음") · \(name)") }
        return answer == .allow
    }
    func downloadBegan() {
        if !allowedDownloads.isEmpty { allowedDownloads.removeFirst() }
        startingDownloads += 1
    }
    func didStart(_ download: DownloadItem) {
        startingDownloads -= 1
        session.received(download)
    }

    func credential(for challenge: URLAuthenticationChallenge, in tab: Tab) async -> URLCredential? {
        notices.append("서버 로그인창을 막았습니다. 사용자가 직접 로그인해야 합니다: \(challenge.protectionSpace.host)")
        return nil
    }

    /// 방금 승인한 동작이 띄운 확인창은 사용자가 답한다. 나머지는 취소하고 알린다.
    func answer(_ dialog: PageDialog, in tab: Tab) async -> String? {
        let message = dialog.message.prefix(300)
        if case .confirm = dialog.kind, let agents, !session.isPaused, let lastApproval,
            Date.now.timeIntervalSince(lastApproval) < 5
        {
            let answer = await agents.approvals.ask(
                "\(dialog.host)의 확인창", detail: PolicyGate.oneLine(dialog.message, 300), session: session, timeout: 20)
            notices.append("확인창에 사용자가 답함(\(answer == .allow ? "확인" : "취소")): \(message)")
            return answer == .allow ? "" : nil
        }
        let result = if case .alert = dialog.kind { "닫음" } else { "취소함" }
        notices.append("알림창(\(result)): \(message)")
        return nil
    }

    func files(for parameters: WKOpenPanelParameters, from host: String, in tab: Tab) async -> [URL]? {
        if let upload = approvedUpload {
            approvedUpload = nil
            if upload.host == host { return [upload.file] }
        }
        notices.append("파일 선택창을 막았습니다. 파일은 upload로 첨부하세요.")
        return nil
    }

    func rulesForPopup() -> any TabRules {
        guard let agents else { return self }
        return AITabRules(session: session, agents: agents, loan: loan, isPopup: loan != nil)
    }
    func didOpen(popup: Tab, from opener: Tab) { session.currentTab = popup }
    func didClose(_ tab: Tab) {
        if session.currentTab === tab { session.currentTab = nil }
        // 넘긴 탭이 끝나면 그 로그인을 쓰던 창도 AI에게 남기지 않는다.
        if isUsersTab, let loan { agents?.closePopups(of: loan) }
        agents?.dropFinishedSessions()
    }
    func pageDidClose(_ tab: Tab) { agents?.closeForAI(tab) }

    func cursor(in webView: WKWebView) -> AICursor {
        if let cursor { return cursor }
        let new = AICursor(session: session)
        new.frame = webView.bounds
        webView.addSubview(new)
        cursor = new
        return new
    }
}

extension Tab {
    /// AI가 쓰는 탭이면 그 규칙. 사용자의 탭은 nil이고 AI가 볼 수 없다.
    var ai: AITabRules? { rules as? AITabRules }
    var owner: Session? { ai?.session }
    /// 사용자가 AI에게 넘겨준 탭이나, 그 탭이 띄운 창.
    var isGiven: Bool { ai?.loan != nil }
}
