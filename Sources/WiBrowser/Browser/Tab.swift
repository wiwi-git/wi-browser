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
    /// 이 탭이 든 창의 저장소. 닫으면 nil이다.
    @ObservationIgnored weak var store: TabStore?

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
    /// 위에 고정했다. 고정한 탭은 묶음에 들지 않는다.
    var isPinned = false { didSet { if isPinned, group != nil { group = nil } } }
    var group: TabGroup? { didSet { if group != nil, isPinned { isPinned = false } } }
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
    /// 웹페이지 대신 앱의 화면이 덮고 있다.
    var isCovered: Bool { page.isUnsafe || loadError != nil || isBlank }

    /// 이동을 시작했지만 서버의 응답이 아직 없다. 무엇을 줄지, 파일인지 알 수 없는 때다.
    @ObservationIgnored var awaitsResponse = false
    /// 양식을 보내서 받은 화면이다. 다시 열면 주문이나 글이 두 번 들어갈 수 있다.
    @ObservationIgnored var isFormResult = false
    /// 다음에 열릴 화면이 그런지. 문서가 바뀔 때 `isFormResult`로 옮긴다.
    @ObservationIgnored var nextIsFormResult = false
    /// 저장한 상태를 되살리는 첫 이동을 기다린다.
    @ObservationIgnored var isRestoring = false
    @ObservationIgnored var lastCrash: Date?
    /// 방문 기록에 마지막으로 남긴 주소.
    @ObservationIgnored var recordedURL: URL?
    /// 복원했지만 아직 열지 않은 상태. 탭을 선택할 때 불러온다.
    @ObservationIgnored private(set) var pending: SavedTab?
    @ObservationIgnored private var soundWatch: AnyObject?
    @ObservationIgnored private var watchers: Set<AnyCancellable> = []

    init(id: Int, webView: WKWebView, profile: Profile, rules: any TabRules, onChange: @escaping (Tab) -> Void) {
        self.id = id
        page = Page(webView)
        self.profile = profile
        self.rules = rules
        func follow<T>(_ path: KeyPath<WKWebView, T>, _ apply: @escaping (Tab, T) -> Void) {
            webView.publisher(for: path).dropFirst().sink { [weak self] value in
                MainActor.assumeIsolated {
                    guard let self, self.pending == nil else { return }
                    apply(self, value)
                    onChange(self)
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

    /// 되살리느라 이미 보낸 양식을 다시 보내지 않는다. 주인이 바뀌거나 앱을 다시 켤 때 사용자가 모르게 일어난다.
    func refuseResending(_ url: URL) {
        isFormResult = true
        failedURL = url
        loadError = "양식을 보낸 뒤에 나온 화면이라 다시 열지 않았습니다. 다시 보내면 주문이나 글이 두 번 들어갈 수 있습니다. 다시 시도를 누르면 양식 없이 주소만 엽니다."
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
        if let state = saved.state {
            isRestoring = true
            webView.interactionState = state
        }
        if webView.url == nil, let url = saved.url { webView.load(URLRequest(url: url)) }
    }

    var saved: SavedTab {
        // 처음부터 열지 못한 탭은 되살릴 상태가 없으므로 주소를 다시 연다.
        let neverOpened = webView.url == nil && failedURL != nil && !isFormResult
        var saved = pending ?? SavedTab(
            title: title, url: webView.url == nil ? shownURL : url, profile: profile, state: neverOpened ? nil : webView.interactionState as? Data)
        saved.isPinned = isPinned
        saved.group = group?.id
        return saved
    }
}
