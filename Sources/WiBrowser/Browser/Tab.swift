import Combine
import Foundation
import Observation
import WebKit

@MainActor @Observable
final class Tab: Identifiable {
    let id: Int
    let profile: Profile
    @ObservationIgnored let page: Page
    var webView: WKWebView { page.webView }
    /// 이 탭에서 할 수 있는 일. 탭을 만들 때 정해지고 바뀌지 않는다.
    @ObservationIgnored let rules: any TabRules

    // 화면에 그리는 값. WKWebView의 상태를 따라간다.
    private(set) var title = ""
    private(set) var url: URL?
    private(set) var isLoading = false
    private(set) var progress = 0.0
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    /// 확장의 설정 화면과, 그 화면이 띄운 창. WebKit이 준 설정으로만 열리고, 웹 주소는 열지 못한다.
    var usesExtensionConfiguration = false
    /// 아직 아무것도 열지 않은 새 탭. 첫 페이지가 도착하면 풀린다.
    var isBlank = false
    /// 위에 고정했다. 묶음에는 들지 않는다.
    var isPinned = false
    var group: TabGroup?
    /// 뒤에서 열려 사용자가 아직 보지 않은 탭.
    var isUnseen = false
    private(set) var isPlayingSound = false
    /// 페이지의 영상이 화면을 다 채웠다.
    private(set) var isFullscreen = false
    /// 본문을 크게 보고 있으면 그 글의 주소.
    var readerURL: URL?
    /// 오류 화면이 덮고 있으면 크게 보는 화면은 보이지 않는다.
    var showsReader: Bool { readerURL != nil && loadError == nil && !page.isUnsafe }
    var loadError: String? {
        get { page.loadError }
        set { page.loadError = newValue }
    }
    /// 열지 못한 주소. 문서가 없어 `url`이 비므로, 다시 시도하고 주소창에 보이려면 따로 기억한다.
    var failedURL: URL?
    /// 인증서 문제로 막혔을 때, 사용자가 허용할 수 있는 인증서.
    var blockedCertificate: CertificateExceptions.Entry?
    var shownURL: URL? { failedURL ?? url }

    /// 이동을 시작했지만 서버의 응답이 아직 없다. 무엇을 줄지, 파일인지 알 수 없는 때다.
    @ObservationIgnored var awaitsResponse = false
    @ObservationIgnored var lastCrash: Date?
    /// 방문 기록에 마지막으로 남긴 주소.
    @ObservationIgnored var recordedURL: URL?
    /// 복원했지만 아직 열지 않은 상태. 탭을 선택할 때 불러온다.
    @ObservationIgnored private(set) var pending: SavedTab?
    @ObservationIgnored private var soundWatch: AnyObject?
    @ObservationIgnored private var watchers: Set<AnyCancellable> = []

    init(id: Int, webView: WKWebView, profile: Profile, rules: any TabRules, onChange: @escaping () -> Void) {
        self.id = id
        page = Page(webView)
        self.profile = profile
        self.rules = rules
        func follow<T>(_ path: KeyPath<WKWebView, T>, _ apply: @escaping (Tab, T) -> Void) {
            webView.publisher(for: path).dropFirst().sink { [weak self] value in
                MainActor.assumeIsolated {
                    guard let self, self.pending == nil else { return }
                    apply(self, value)
                    onChange()
                }
            }.store(in: &watchers)
        }
        follow(\.title) { $0.title = $1 ?? "" }
        follow(\.url) { $0.url = $1 }
        follow(\.isLoading) { $0.isLoading = $1 }
        follow(\.estimatedProgress) { $0.progress = $1 }
        follow(\.canGoBack) { $0.canGoBack = $1 }
        follow(\.canGoForward) { $0.canGoForward = $1 }
        follow(\.fullscreenState) { $0.isFullscreen = $1 == .inFullscreen }
        soundWatch = webView.watchSound { [weak self] in self?.isPlayingSound = $0 }
    }

    var label: String { title.isEmpty ? url?.host() ?? "새 탭" : title }

    func clearError() {
        loadError = nil
        failedURL = nil
        blockedCertificate = nil
    }

    func restore(_ saved: SavedTab) {
        pending = saved
        title = saved.title
        url = saved.url
        isBlank = saved.url == nil
        isPinned = saved.isPinned == true
    }

    func wake() {
        guard let saved = pending else { return }
        pending = nil
        if let state = saved.state { webView.interactionState = state }
        if webView.url == nil, let url = saved.url { webView.load(URLRequest(url: url)) }
    }

    var saved: SavedTab {
        var saved = pending ?? SavedTab(title: title, url: url, profile: profile, state: webView.interactionState as? Data)
        saved.isPinned = isPinned
        saved.group = group?.id
        return saved
    }
}
