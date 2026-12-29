import AppKit
import Observation
import WebKit
import WiProtocol

@MainActor @Observable
final class TabStore: NSObject {
    @ObservationIgnored static let world = makeWorld()
    private(set) var tabs: [Tab] = []
    private(set) var selected: Tab?
    let downloads: Downloads
    let gate: PolicyGate
    var approvals: Approvals { gate.approvals }
    private(set) var sessions: [Session] = []
    @ObservationIgnored let container = NSView()
    @ObservationIgnored private var nextID = 1
    @ObservationIgnored private var configurations: [Profile: WKWebViewConfiguration] = [:]
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private let certificates = CertificateExceptions()
    /// 검증용: AI가 연 탭을 바로 앞에 보인다.
    @ObservationIgnored var followsAI = false
    @ObservationIgnored var pickFiles = Dialogs.pickFiles
    private let paths: AppPaths

    init(paths: AppPaths = AppPaths()) {
        self.paths = paths
        downloads = Downloads(folder: paths.downloads)
        gate = PolicyGate(approvals: Approvals(), permissions: SitePermissions(paths: paths))
        super.init()
        for profile in [Profile.personal, .ai] {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = profile.dataStore(paths)
            configuration.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
            configuration.preferences.isElementFullscreenEnabled = true
            configurations[profile] = configuration
        }
        // 읽기 스크립트는 AI 프로필에만 넣는다. 개인 탭의 페이지에는 아무것도 넣지 않는다.
        let ai = configurations[.ai]!
        ai.preferences.inactiveSchedulingPolicy = .none
        ai.userContentController.addUserScript(WKUserScript(
            source: PageScript.source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: Self.world))
        ai.userContentController.add(self, contentWorld: Self.world, name: "wi")
    }

    /// closed shadow root를 읽을 수 있는 격리된 월드.
    private static func makeWorld() -> WKContentWorld {
        if #available(macOS 27.0, *) {
            let configuration = WKContentWorld.Configuration()
            configuration.allowAccessingClosedShadowRoots = true
            return WKContentWorld(configuration: configuration)
        }
        // macOS 26에는 공식 API가 없다. 비공개 설정이 있으면 쓰고, 없으면 closed shadow root만 못 읽는다.
        if let type = NSClassFromString("_WKContentWorldConfiguration") as? NSObject.Type {
            let configuration = type.init()
            let make = NSSelectorFromString("_worldWithConfiguration:")
            if configuration.responds(to: NSSelectorFromString("setAllowAccessToClosedShadowRoots:")),
                WKContentWorld.responds(to: make)
            {
                configuration.setValue(true, forKey: "allowAccessToClosedShadowRoots")
                if let world = (WKContentWorld.self as AnyObject).perform(make, with: configuration)?
                    .takeUnretainedValue() as? WKContentWorld
                {
                    return world
                }
            }
        }
        return .world(name: "wi-browser")
    }

    // MARK: 탭 열고 닫기

    @discardableResult
    func open(_ url: URL?, profile: Profile = .personal, owner: Session? = nil, select: Bool) -> Tab {
        let tab = attach(
            WKWebView(frame: container.bounds, configuration: configurations[profile]!), profile: profile, owner: owner)
        if select || selected == nil { self.select(tab) }
        if let url { tab.webView.load(URLRequest(url: url)) }
        return tab
    }

    /// 보이지 않는 탭도 숨기지 않고 선택된 탭 뒤에 둔다. 그래야 WebKit이 멈추지 않고 입력을 받는다.
    private func attach(_ webView: WKWebView, profile: Profile, owner: Session?) -> Tab {
        let tab = Tab(id: nextID, webView: webView, profile: profile, owner: owner) { [weak self] in self?.saveSoon() }
        nextID += 1
        webView.frame = container.bounds
        webView.autoresizingMask = [.width, .height]
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        container.addSubview(webView, positioned: .below, relativeTo: container.subviews.first)
        tabs.append(tab)
        saveSoon()
        return tab
    }

    func select(_ tab: Tab) {
        guard tabs.contains(where: { $0 === tab }) else { return }
        selected = tab
        container.subviews = tabs.filter { $0 !== tab }.map(\.webView) + [tab.webView]
        tab.wake()
        saveSoon()
    }

    /// 탭을 닫는다. 마지막 탭이면 빈 탭을 하나 연다.
    func close(_ tab: Tab) {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        tabs.remove(at: index)
        tab.webView.stopLoading()
        tab.webView.navigationDelegate = nil
        tab.webView.uiDelegate = nil
        tab.webView.removeFromSuperview()
        if tab.owner?.currentTab === tab { tab.owner?.currentTab = nil }
        if selected === tab {
            selected = nil
            // AI 탭으로 갑자기 넘어가지 않도록 사용자의 탭을 먼저 고른다.
            let mine = tabs.filter { $0.owner == nil }
            let near = mine.last { ($0.id) < tab.id } ?? mine.first
            if let near { select(near) } else { open(nil, select: true) }
        }
        dropFinishedSessions()
        saveSoon()
    }

    // MARK: AI 연결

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
    private func dropFinishedSessions() {
        sessions.removeAll { session in !session.connected && !tabs.contains { $0.owner === session } }
    }

    func pause(_ session: Session, _ reason: String) {
        session.pause(reason)
        approvals.cancel(session)
    }

    func setPermission(_ host: String, _ level: SitePermissions.Level?) {
        gate.permissions.set(host, level)
        // 이미 열린 페이지에 들어 있는 차단된 프레임을 걷어낸다.
        for tab in tabs where tab.owner != nil {
            if tab.frames.values.contains(where: { gate.permissions.level($0.securityOrigin.host) == .block }) { tab.webView.reload() }
        }
    }

    func tab(for webView: WKWebView?) -> Tab? { tabs.first { $0.webView === webView } }

    // MARK: 저장과 복원

    /// 사용자의 탭만 저장한다. AI의 탭은 연결이 끝나면 이어서 쓸 주인이 없다.
    func save() {
        saving?.cancel()
        saving = nil
        let mine = tabs.filter { $0.owner == nil }
        let saved = SavedTabs(tabs: mine.map(\.saved), selected: mine.firstIndex { $0 === selected } ?? 0)
        guard let data = try? JSONEncoder().encode(saved), (try? paths.prepare()) != nil else { return }
        let url = URL(filePath: paths.tabs)
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: paths.tabs)
    }

    private func saveSoon() {
        guard saving == nil else { return }
        saving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self?.save() }
        }
    }

    func restore() {
        if let data = try? Data(contentsOf: URL(filePath: paths.tabs)),
            let saved = try? JSONDecoder().decode(SavedTabs.self, from: data)
        {
            for item in saved.tabs {
                attach(
                    WKWebView(frame: container.bounds, configuration: configurations[item.profile]!),
                    profile: item.profile, owner: nil
                ).restore(item)
            }
            if !tabs.isEmpty { select(tabs[min(max(saved.selected, 0), tabs.count - 1)]) }
        }
        if tabs.isEmpty { open(nil, select: true) }
    }
}

extension TabStore: WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let token = message.body as? String, let tab = tab(for: message.webView) else { return }
        if message.frameInfo.isMainFrame { tab.frames.removeAll() }
        tab.frames[token] = message.frameInfo
    }
}

// MARK: - 이동과 다운로드

extension TabStore: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let tab = tab(for: webView), let url = action.request.url else { return .cancel }
        if tab.owner != nil, gate.permissions.level(url.host() ?? "") == .block {
            tab.notices.append("사용자가 차단한 사이트라 열지 않았습니다: \(url.host() ?? "")")
            return .cancel
        }
        if action.shouldPerformDownload { return await allowDownload(tab, url) ? .download : .cancel }
        let scheme = url.scheme?.lowercased() ?? ""
        if !["http", "https", "about", "blob", "data"].contains(scheme) {
            // mailto: 같은 다른 앱의 주소는 사용자가 직접 눌렀을 때만 넘긴다.
            if tab.owner != nil {
                tab.notices.append("다른 앱을 여는 주소를 막았습니다: \(scheme)")
            } else if action.navigationType == .linkActivated, scheme != "file", scheme != "javascript" {
                NSWorkspace.shared.open(url)
            }
            return .cancel
        }
        if tab.owner == nil, action.navigationType == .linkActivated,
            action.modifierFlags.contains(.command) || action.buttonNumber == 2
        {
            open(url, profile: tab.profile, select: action.modifierFlags.contains(.shift))
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        guard !response.canShowMIMEType || disposition.lowercased().hasPrefix("attachment") else { return .allow }
        guard let tab = tab(for: webView) else { return .cancel }
        return await allowDownload(tab, response.response.url) ? .download : .cancel
    }

    /// AI의 다운로드는 사용자에게 묻는다. 도구 결과는 답을 기다리지 않고, 답은 다음 결과에 실린다.
    private func allowDownload(_ tab: Tab, _ url: URL?) async -> Bool {
        guard let session = tab.owner else { return true }
        let name = PolicyGate.oneLine(url?.lastPathComponent ?? "", 80), host = url?.host() ?? ""
        if session.isPaused { return false }
        tab.notices.append("다운로드는 사용자의 승인을 기다리는 중입니다: \(name)")
        let answer = await approvals.ask("\(session.label)이(가) \(host)에서 파일을 받으려고 합니다", detail: name, session: session)
        tab.notices.append(answer == .allow ? "사용자가 다운로드를 허용했습니다: \(name)" : "사용자가 다운로드를 허용하지 않았습니다: \(name)")
        return answer == .allow
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        downloads.start(download)
    }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        downloads.start(download)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        tab(for: webView)?.clearError()
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error
    ) {
        // 다른 이동으로 취소됐거나(-999) 다운로드로 바뀐 것(WebKit 102)은 오류가 아니다.
        let error = error as NSError
        if error.code == NSURLErrorCancelled || (error.domain == "WebKitErrorDomain" && error.code == 102) { return }
        guard let tab = tab(for: webView) else { return }
        tab.failedURL = error.userInfo[NSURLErrorFailingURLErrorKey] as? URL
        // 인증서 예외는 사용자의 탭에서만 허용할 수 있다.
        tab.blockedCertificate = tab.owner == nil ? CertificateExceptions.entry(from: error) : nil
        tab.loadError = error.localizedDescription
    }

    func webView(
        _ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard let tab = tab(for: webView) else { return (.performDefaultHandling, nil) }
        let space = challenge.protectionSpace
        switch space.authenticationMethod {
        case NSURLAuthenticationMethodServerTrust:
            guard tab.owner == nil, let trust = space.serverTrust,
                certificates.contains(CertificateExceptions.entry(host: space.host, trust: trust))
            else { return (.performDefaultHandling, nil) }
            return (.useCredential, URLCredential(trust: trust))
        case NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodNTLM:
            guard tab.owner == nil, let window = webView.window else {
                tab.notices.append("서버 로그인창을 막았습니다. 사용자가 직접 로그인해야 합니다: \(space.host)")
                return (.performDefaultHandling, nil)
            }
            if selected !== tab { select(tab) }
            guard let credential = await Dialogs.credential(for: challenge, in: window) else {
                return (.performDefaultHandling, nil)
            }
            return (.useCredential, credential)
        default:
            return (.performDefaultHandling, nil)
        }
    }

    /// 사용자가 위험을 확인하고 막힌 페이지를 연다.
    func openDespiteCertificate(_ tab: Tab) {
        guard tab.owner == nil, let entry = tab.blockedCertificate, let url = tab.failedURL else { return }
        certificates.allow(entry)
        tab.clearError()
        tab.webView.load(URLRequest(url: url))
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let tab = tab(for: webView) else { return }
        defer { tab.lastCrash = .now }
        // 바로 또 죽는 페이지를 끝없이 다시 열지 않는다.
        if let last = tab.lastCrash, Date.now.timeIntervalSince(last) < 30 {
            tab.loadError = "이 페이지가 반복해서 중단되었습니다."
        } else {
            webView.reload()
        }
    }
}

// MARK: - 창, 알림, 권한

extension TabStore: WKUIDelegate {
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard let opener = tab(for: webView) else { return nil }
        let popup = attach(
            WKWebView(frame: container.bounds, configuration: configuration), profile: opener.profile, owner: opener.owner)
        if let session = opener.owner {
            session.currentTab = popup
        } else if selected === opener {
            select(popup)
        }
        return popup.webView
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let tab = tab(for: webView) { close(tab) }
    }

    func webView(
        _ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo
    ) async {
        _ = await dialog(webView, message, frame, buttons: ["확인"], aiResult: "닫음")
    }

    func webView(
        _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo
    ) async -> Bool {
        await dialog(webView, message, frame, buttons: ["확인", "취소"], aiResult: "취소함") != nil
    }

    func webView(
        _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
        initiatedByFrame frame: WKFrameInfo
    ) async -> String? {
        await dialog(webView, prompt, frame, buttons: ["확인", "취소"], input: defaultText ?? "", aiResult: "취소함")
    }

    /// AI 탭에서는 항상 취소하고 알린다.
    private func dialog(
        _ webView: WKWebView, _ message: String, _ frame: WKFrameInfo, buttons: [String], input: String? = nil,
        aiResult: String
    ) async -> String? {
        guard let tab = tab(for: webView) else { return nil }
        // 방금 승인한 동작이 띄운 확인창은 사용자가 답한다. 나머지는 취소한다.
        if let session = tab.owner, buttons.count == 2, input == nil, !session.isPaused,
            let approved = tab.lastApproval, Date.now.timeIntervalSince(approved) < 5
        {
            let answer = await approvals.ask(
                "\(frame.securityOrigin.host)의 확인창", detail: PolicyGate.oneLine(message, 300), session: session, timeout: 20)
            tab.notices.append("확인창에 사용자가 답함(\(answer == .allow ? "확인" : "취소")): \(message.prefix(300))")
            return answer == .allow ? "" : nil
        }
        guard tab.owner == nil, let window = webView.window else {
            tab.notices.append("알림창(\(aiResult)): \(message.prefix(300))")
            return nil
        }
        if selected !== tab { select(tab) }
        return await Dialogs.message(
            message, from: frame.securityOrigin.host, buttons: buttons, input: input, in: window)
    }

    func webView(
        _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo
    ) async -> [URL]? {
        guard let tab = tab(for: webView) else { return nil }
        guard tab.owner == nil, let window = webView.window else {
            if let upload = tab.approvedUpload {
                tab.approvedUpload = nil
                if upload.host == frame.securityOrigin.host { return [upload.file] }
            }
            tab.notices.append("파일 선택창을 막았습니다. 파일은 upload로 첨부하세요.")
            return nil
        }
        return await pickFiles(parameters, window)
    }

    func webView(
        _ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
        initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType
    ) async -> WKPermissionDecision {
        guard let tab = tab(for: webView), tab.owner == nil else { return .deny }
        return .prompt
    }
}
