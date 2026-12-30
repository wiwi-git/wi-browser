import Foundation
import NaturalLanguage
import Observation
import WebKit
import WiProtocol

/// 창 오른쪽의 구글 번역. 구글이 다른 페이지 안에 넣는 것을 막아, 따로 둔 웹뷰에 연다.
///
/// 탭이 아니어서 AI가 볼 수 없다. 저장소도 따로 두어, 번역한 글이 내 탭의 구글 로그인과 이어지지 않는다.
@MainActor @Observable
final class Translator: NSObject {
    private(set) var isShown = false
    private(set) var loadError: String?
    /// 고른 글이 길어 앞부분만 넣었다.
    private(set) var isCut = false
    /// 처음 열 때 만든다.
    @ObservationIgnored private(set) lazy var webView = makeWebView()
    @ObservationIgnored private var isLoaded = false
    /// 마지막으로 번역하려던 글. 열지 못했을 때 다시 쓴다.
    @ObservationIgnored private var lastText = ""
    /// 지금 열린 화면에 앱이 정해 준 옮길 말. 주소의 것이 이와 다르면 사용자가 패널에서 고른 것이다.
    @ObservationIgnored private var requestedTarget: String?
    /// 여는 중인 주소의 옮길 말. 열린 뒤에야 `requestedTarget`이 된다.
    @ObservationIgnored private var pendingTarget: String?
    @ObservationIgnored private var userTarget: String?
    @ObservationIgnored var home = URL(string: "https://translate.google.com/")!
    /// 번역 밖으로 나가는 링크는 보통 탭에 연다.
    @ObservationIgnored var openElsewhere: (URL) -> Void = { _ in }

    @ObservationIgnored private let store: WKWebsiteDataStore

    /// 비우지 않는다. 비우면 구글의 안내 창이 앱을 켤 때마다 다시 뜬다.
    func clearSites() async { await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) }

    init(paths: AppPaths) {
        store = paths.isTest ? .nonPersistent() : WKWebsiteDataStore(forIdentifier: UUID(uuidString: "3C9A7F12-5D84-4B6E-A1F0-92E4D7B8C653")!)
    }

    func show() {
        isShown = true
        if !isLoaded || loadError != nil { load(lastText) }
    }
    func hide() { isShown = false }

    func translate(_ text: String) {
        isShown = true
        load(text)
    }

    func retry() { load(lastText) }

    /// 새 탭은 내 구글 로그인과 방문 기록에 이어지므로 글은 빼고 말의 짝만 옮긴다.
    var addressWithoutText: URL {
        guard let url = webView.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false), url.host() == home.host() else { return home }
        parts.queryItems = parts.queryItems?.filter { ["sl", "tl", "op"].contains($0.name) }
        parts.fragment = nil
        return parts.url ?? home
    }

    private func load(_ text: String) {
        isLoaded = true
        loadError = nil
        lastText = text
        if let now = Self.value("tl", in: webView.url), now != requestedTarget { userTarget = now }
        let (url, isCut) = Self.address(home, text: text, chosen: userTarget, mine: Locale.preferredLanguages.first ?? "ko")
        pendingTarget = Self.value("tl", in: url)
        self.isCut = isCut
        webView.load(URLRequest(url: url))
    }

    /// 주소가 이보다 길면 구글이 받지 않는다.
    static let longest = 12_000

    /// 사용자가 패널에서 고른 말, 없으면 이 맥의 말로 옮긴다. 이미 그 말로 쓴 글이면 영어로, 영어면 이 맥의 말로 옮긴다.
    static func address(_ home: URL, text: String, chosen: String?, mine: String) -> (URL, isCut: Bool) {
        func base(_ code: String) -> String { String(code.prefix { $0 != "-" }).lowercased() }
        // 중국어는 간체와 번체를 가려야 한다.
        let mine = base(mine) == "zh" ? (mine.contains("Hant") || mine.contains("TW") || mine.contains("HK") ? "zh-TW" : "zh-CN") : base(mine)
        let written = NLLanguageRecognizer.dominantLanguage(for: text).map { base($0.rawValue) }
        let target = [chosen, mine, "en"].compactMap { $0 }.first { base($0) != written } ?? mine
        func url(_ text: String) -> URL {
            var parts = URLComponents(url: home, resolvingAgainstBaseURL: false)!
            parts.queryItems = [.init(name: "sl", value: "auto"), .init(name: "tl", value: target), .init(name: "op", value: "translate")]
            if !text.isEmpty { parts.queryItems!.append(.init(name: "text", value: text)) }
            // 그냥 두면 받는 쪽이 +를 빈칸으로 읽는다.
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacing("+", with: "%2B")
            return parts.url!
        }
        let whole = url(text)
        guard whole.absoluteString.utf8.count > longest else { return (whole, false) }
        var fits = 0, over = text.count
        while over - fits > 1 {
            let middle = (fits + over) / 2
            if url(String(text.prefix(middle))).absoluteString.utf8.count > longest { over = middle } else { fits = middle }
        }
        return (url(String(text.prefix(fits))), true)
    }

    private static func value(_ name: String, in url: URL?) -> String? {
        url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first { $0.name == name }?.value
    }

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        configuration.applicationNameForUserAgent = Profile.userAgentName
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 410, height: 600), configuration: configuration)
        view.navigationDelegate = self
        view.uiDelegate = self
        return view
    }

    /// 구글의 쿠키 동의 화면은 번역으로 되돌아온다.
    private func staysHere(_ url: URL) -> Bool { url.host() == home.host() || url.host() == "consent.google.com" || url.scheme == "about" }
}

extension Translator: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard !action.shouldPerformDownload, let url = action.request.url else { return .cancel }
        if action.targetFrame?.isMainFrame == false || staysHere(url) { return .allow }
        if action.navigationType == .linkActivated, url.recordable != nil { openElsewhere(url) }
        return .cancel
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if response.isForMainFrame, let status = (response.response as? HTTPURLResponse)?.statusCode, status >= 400 {
            loadError = "구글 번역이 응답하지 않습니다(\(status))."
            return .cancel
        }
        return response.canShowMIMEType ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.navigationType == .linkActivated, let url = action.request.url, url.recordable != nil { openElsewhere(url) }
        return nil
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { requestedTarget = pendingTarget }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        let error = error as NSError
        // 앱이 스스로 막은 것(102)과 새 이동으로 취소된 것은 오류가 아니다.
        if error.code != NSURLErrorCancelled, !(error.domain == "WebKitErrorDomain" && error.code == 102) { loadError = error.localizedDescription }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // 패널에서 고쳐 쓴 글은 주소에 남아 있다.
        lastText = Self.value("text", in: webView.url) ?? lastText
        loadError = "번역 화면이 중단되었습니다."
    }
}
