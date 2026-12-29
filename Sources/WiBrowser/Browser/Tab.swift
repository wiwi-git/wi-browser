import Combine
import Foundation
import Observation
import WebKit
import WiProtocol

/// 쿠키와 로그인 상태를 담는 저장소. 둘은 서로 섞이지 않는다.
enum Profile: String, Codable {
    case personal, ai

    @MainActor
    func dataStore(_ paths: AppPaths) -> WKWebsiteDataStore {
        // 테스트는 메모리에만 두거나, 재실행을 시험할 때만 따로 정한 저장소를 쓴다.
        if paths.isTest { return paths.testStore.map { WKWebsiteDataStore(forIdentifier: $0) } ?? .nonPersistent() }
        let id = switch self {
        case .personal: "6E0B5B0C-4C1D-4E0E-9B7C-0A1B2C3D4E5F"
        case .ai: "B2D7C4E1-93A6-4F58-8E21-7C5D90AB3F64"
        }
        return WKWebsiteDataStore(forIdentifier: UUID(uuidString: id)!)
    }
}

@MainActor @Observable
final class Tab: Identifiable {
    let id: Int
    let profile: Profile
    @ObservationIgnored let webView: WKWebView
    /// 이 탭을 연 AI 세션. 사용자가 연 탭은 nil이고 AI가 볼 수 없다.
    let owner: Session?

    // 화면에 그리는 값. WKWebView의 상태를 따라간다.
    private(set) var title = ""
    private(set) var url: URL?
    private(set) var isLoading = false
    private(set) var progress = 0.0
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    var loadError: String?
    /// 열지 못한 주소. 문서가 없어 `url`이 비므로, 다시 시도하고 주소창에 보이려면 따로 기억한다.
    var failedURL: URL?
    /// 인증서 문제로 막혔을 때, 사용자가 허용할 수 있는 인증서.
    var blockedCertificate: CertificateExceptions.Entry?
    var shownURL: URL? { failedURL ?? url }

    /// 문서 토큰 → 프레임. 문서가 바뀌면 토큰도 바뀐다.
    @ObservationIgnored var frames: [String: WKFrameInfo] = [:]
    @ObservationIgnored var frameNumbers: [String: Int] = [:]
    @ObservationIgnored var lastSnapshot: Snapshot?
    /// AI 탭에서 앱이 대신 처리한 일(알림창, 막은 다운로드 등). 다음 도구 결과에 싣는다.
    @ObservationIgnored var notices: [String] = []
    /// 사용자가 승인한 업로드. 승인한 도메인이 파일을 요청할 때 한 번만 넘긴다.
    @ObservationIgnored var approvedUpload: (file: URL, host: String)?
    /// 마지막으로 위험 동작을 승인받은 시각. 그 동작이 띄운 확인창만 사용자에게 다시 묻는다.
    @ObservationIgnored var lastApproval: Date?
    /// 마지막 화면 그림의 크기. 창 크기가 바뀌면 그림의 좌표를 쓸 수 없다.
    @ObservationIgnored var shotSize: CGSize?
    @ObservationIgnored private(set) lazy var cursor: AICursor? = owner.map {
        let cursor = AICursor(session: $0)
        cursor.frame = webView.bounds
        webView.addSubview(cursor)
        return cursor
    }
    @ObservationIgnored var lastCrash: Date?
    /// 복원했지만 아직 열지 않은 상태. 탭을 선택할 때 불러온다.
    @ObservationIgnored private(set) var pending: SavedTab?
    @ObservationIgnored private var watchers: Set<AnyCancellable> = []

    init(id: Int, webView: WKWebView, profile: Profile, owner: Session?, onChange: @escaping () -> Void) {
        self.id = id
        self.webView = webView
        self.profile = profile
        self.owner = owner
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
    }

    var label: String { title.isEmpty ? url?.host() ?? "새 탭" : title }

    var host: String { webView.url?.host() ?? "" }
    /// CSS 픽셀 하나가 화면에서 차지하는 크기.
    var scale: CGFloat { webView.pageZoom * webView.magnification }
    /// 보이는 화면의 CSS 픽셀 크기.
    var viewport: CGSize { CGSize(width: webView.bounds.width / scale, height: webView.bounds.height / scale) }

    func clearError() {
        loadError = nil
        failedURL = nil
        blockedCertificate = nil
    }

    func number(forFrame token: String) -> Int {
        if let number = frameNumbers[token] { return number }
        let number = frameNumbers.count + 1
        frameNumbers[token] = number
        return number
    }

    func restore(_ saved: SavedTab) {
        pending = saved
        title = saved.title
        url = saved.url
    }

    func wake() {
        guard let saved = pending else { return }
        pending = nil
        if let state = saved.state { webView.interactionState = state }
        if webView.url == nil, let url = saved.url { webView.load(URLRequest(url: url)) }
    }

    var saved: SavedTab {
        pending ?? SavedTab(title: title, url: url, profile: profile, state: webView.interactionState as? Data)
    }
}

struct SavedTab: Codable {
    var title: String
    var url: URL?
    var profile: Profile
    var state: Data?
}

struct SavedTabs: Codable {
    var tabs: [SavedTab]
    var selected: Int
}
