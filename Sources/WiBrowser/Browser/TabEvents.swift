import WebKit

/// WebKit이 알려 오는 일을 탭에 전한다. 허용할지는 탭의 규칙이 정한다.
@MainActor
final class TabEvents: NSObject {
    private weak var store: TabStore?

    init(store: TabStore) { self.store = store }

    private func tab(_ webView: WKWebView) -> Tab? { store?.tab(for: webView) }
}

// MARK: - 이동과 다운로드

private extension URL {
    /// 스크립트가 페이지 안에서 만든 자료의 주소.
    var isMadeByPage: Bool { ["blob", "data"].contains(scheme?.lowercased() ?? "") }
}

extension TabEvents: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        let isPage = action.targetFrame?.isMainFrame != false
        guard let tab = tab(webView), let url = action.request.url, tab.rules.allows(url, isPage: isPage) else { return .cancel }
        let isRepeat = [.reload, .backForward, .formResubmitted].contains(action.navigationType)
        let isForm = action.request.httpMethod == "POST", isRestoring = tab.isRestoring
        if isPage, action.targetFrame != nil { (tab.isRestoring, tab.nextIsFormResult) = (false, isForm) }
        if isRestoring, isForm {
            if isPage { tab.refuseResending(url) }
            return .cancel
        }
        if isRepeat, isForm, !tab.rules.allowsResubmission() { return .cancel }
        if action.shouldPerformDownload {
            // 페이지가 만든 파일은 서버에 요청하지 않고, 주소에 이름도 없다. 이름을 아는 `Downloads`에서 묻는다.
            if url.isMadeByPage { return .download }
            return await tab.rules.allowsDownload(url.lastPathComponent, from: url.host() ?? "") ? .download : .cancel
        }
        let clicked = action.navigationType == .linkActivated
        if tab.usesExtensionConfiguration, isPage, url.recordable != nil {
            // 확장의 페이지를 연 웹뷰로는 웹 주소를 열 수 없다.
            store?.open(url, select: true)
            return .cancel
        }
        if url.isExtensionPage { return tab.rules.allowsExtensionPages ? .allow : .cancel }
        guard ["http", "https", "about", "blob", "data"].contains(url.scheme?.lowercased() ?? "") else {
            tab.rules.openExternally(url, clicked: clicked)
            return .cancel
        }
        // WebKit은 휠 버튼을 4로 알린다. 왼쪽은 1, 오른쪽은 2다.
        if tab.rules.opensLinksInNewTab, clicked, action.modifierFlags.contains(.command) || action.buttonNumber == 4 {
            store?.open(url, profile: tab.profile, select: action.modifierFlags.contains(.shift)).group = tab.group
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition") ?? ""
        guard !response.canShowMIMEType || disposition.lowercased().hasPrefix("attachment") else { return .allow }
        return await tab(webView)?.rules.allowsDownload(
            response.response.suggestedFilename ?? "", from: response.response.url?.host() ?? "") == true ? .download : .cancel
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        guard navigationAction.request.url?.isMadeByPage == true else { return start(download, in: webView) }
        let rules = tab(webView)?.rules, host = navigationAction.sourceFrame.securityOrigin.host
        var hasBegun = false
        store?.downloads.start(download, asking: { name in
            guard await rules?.allowsDownload(name, from: host) == true else { return false }
            rules?.downloadBegan()
            hasBegun = true
            return true
        }) {
            // 묻기 전에 실패한 것도 알린다.
            if !hasBegun { rules?.downloadBegan() }
            rules?.didStart($0)
        }
    }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        start(download, in: webView)
    }

    private func start(_ download: WKDownload, in webView: WKWebView) {
        let rules = tab(webView)?.rules
        rules?.downloadBegan()
        store?.downloads.start(download) { rules?.didStart($0) }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard let tab = tab(webView) else { return }
        tab.clearError()
        tab.awaitsResponse = true
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        tab(webView)?.awaitsResponse = false
        tab(webView)?.page.didChangeDocument()
        tab(webView)?.isBlank = false
        if let tab = tab(webView) { tab.isFormResult = tab.nextIsFormResult }
        tab(webView)?.readerURL = nil
        if let store, tab(webView)?.rules.belongsToUser == true { webView.pageZoom = store.siteZoom.zoom(for: webView.url) }
        store?.readAloud.stop(for: webView)
        if let tab = tab(webView) { store?.floatingVideo.didLeavePage(of: tab) }
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error
    ) {
        // 다른 이동으로 취소됐거나(-999) 다운로드로 바뀐 것(WebKit 102)은 오류가 아니다.
        let error = error as NSError
        // 새 이동이 앞의 이동을 취소한 것이면 응답은 아직 기다리는 중이다.
        if error.code != NSURLErrorCancelled || !webView.isLoading { tab(webView)?.awaitsResponse = false }
        if error.code == NSURLErrorCancelled || (error.domain == "WebKitErrorDomain" && error.code == 102) { return }
        guard let tab = tab(webView) else { return }
        tab.failedURL = error.userInfo[NSURLErrorFailingURLErrorKey] as? URL
        tab.blockedCertificate = tab.rules.usesCertificateExceptions ? CertificateExceptions.entry(from: error) : nil
        tab.loadError = error.localizedDescription
    }

    func webView(
        _ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard let tab = tab(webView) else { return (.performDefaultHandling, nil) }
        let credential: URLCredential? = switch challenge.protectionSpace.authenticationMethod {
        case NSURLAuthenticationMethodServerTrust: exception(for: challenge.protectionSpace, in: tab)
        case NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodNTLM:
            await tab.rules.credential(for: challenge, in: tab)
        default: nil
        }
        return credential.map { (.useCredential, $0) } ?? (.performDefaultHandling, nil)
    }

    /// 사용자가 위험을 확인하고 허용한 인증서.
    private func exception(for space: URLProtectionSpace, in tab: Tab) -> URLCredential? {
        guard tab.rules.usesCertificateExceptions, let trust = space.serverTrust,
            store?.certificates.contains(CertificateExceptions.entry(host: space.host, trust: trust)) == true
        else { return nil }
        return URLCredential(trust: trust)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard let tab = tab(webView) else { return }
        tab.awaitsResponse = false
        defer { tab.lastCrash = .now }
        // 바로 또 죽는 페이지를 끝없이 다시 열지 않는다.
        if let last = tab.lastCrash, Date.now.timeIntervalSince(last) < 30 {
            tab.readerURL = nil
            tab.loadError = "이 페이지가 반복해서 중단되었습니다."
        } else {
            webView.reload()
        }
    }
}

// MARK: - 창, 알림, 권한

extension TabEvents: WKUIDelegate {
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard let store, let tab = tab(webView) else { return nil }
        if tab.usesExtensionConfiguration, let url = action.request.url, url.recordable != nil {
            store.open(url, select: true)
            return nil
        }
        return store.openPopup(from: tab, configuration).webView
    }

    /// WebKit이 사기 사이트 경고를 띄웠다. 공개된 알림이 없어 WebKit 내부의 이름을 쓴다.
    @objc(_webViewDidShowSafeBrowsingWarning:)
    func webViewDidShowSafeBrowsingWarning(_ webView: WKWebView) { tab(webView)?.page.markUnsafe() }

    func webViewDidClose(_ webView: WKWebView) {
        if let tab = tab(webView) { tab.rules.pageDidClose(tab) }
    }

    func webView(
        _ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo
    ) async {
        _ = await answer(webView, .alert, message, frame)
    }

    func webView(
        _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo
    ) async -> Bool {
        await answer(webView, .confirm, message, frame) != nil
    }

    func webView(
        _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
        initiatedByFrame frame: WKFrameInfo
    ) async -> String? {
        await answer(webView, .prompt(defaultText ?? ""), prompt, frame)
    }

    private func answer(
        _ webView: WKWebView, _ kind: PageDialog.Kind, _ message: String, _ frame: WKFrameInfo
    ) async -> String? {
        guard let tab = tab(webView) else { return nil }
        return await tab.rules.answer(PageDialog(kind: kind, message: message, host: frame.securityOrigin.host), in: tab)
    }

    func webView(
        _ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo
    ) async -> [URL]? {
        guard let tab = tab(webView) else { return nil }
        return await tab.rules.files(for: parameters, from: frame.securityOrigin.host, in: tab)
    }

    func webView(
        _ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
        initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType
    ) async -> WKPermissionDecision {
        tab(webView)?.rules.mediaPermission ?? .deny
    }
}
