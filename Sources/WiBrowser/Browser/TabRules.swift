import WebKit

/// 페이지가 띄우려는 알림창.
struct PageDialog {
    enum Kind { case alert, confirm, prompt(String) }
    let kind: Kind
    let message: String
    let host: String
}

/// 탭에서 웹페이지가 요청한 일을 어떻게 처리할지 정한다. 탭의 주인에 따라 구현이 다르다.
@MainActor
protocol TabRules: AnyObject {
    /// 사용자가 연 탭이면 저장하고, 다른 탭을 닫을 때 먼저 고른다.
    var belongsToUser: Bool { get }
    /// 사용자가 보던 탭. AI에게 넘긴 동안에도 그렇다. 저장하고, 고정을 지키고, 닫으면 다시 열 수 있게 한다.
    var isUsersTab: Bool { get }
    /// 사이드바에서 사용자의 탭 다음에 놓이는 차례.
    var order: Int { get }
    /// 사용자가 허용한 인증서 예외를 쓸 수 있는지.
    var usesCertificateExceptions: Bool { get }
    /// ⌘클릭과 가운데 클릭으로 새 탭을 여는지.
    var opensLinksInNewTab: Bool { get }
    /// 확장 프로그램의 페이지를 열 수 있는지.
    var allowsExtensionPages: Bool { get }
    var mediaPermission: WKPermissionDecision { get }

    /// `isPage`는 프레임이 아니라 탭 전체가 옮겨 가는 경우다.
    func allows(_ url: URL, isPage: Bool) -> Bool
    /// 뒤로 가기나 새로고침으로 이미 보낸 양식을 또 보내도 되는지.
    func allowsResubmission() -> Bool
    /// 웹이 아닌 주소. `clicked`는 링크를 눌러서 온 경우다.
    func openExternally(_ url: URL, clicked: Bool)
    func allowsDownload(_ name: String, from host: String) async -> Bool
    /// 허용한 다운로드를 WebKit이 시작했다. 파일은 아직 모른다.
    func downloadBegan()
    /// 허용한 다운로드의 파일이 정해졌다. 받지 못하고 끝난 것도 알린다.
    func didStart(_ download: DownloadItem)
    func credential(for challenge: URLAuthenticationChallenge, in tab: Tab) async -> URLCredential?
    /// 확인을 누르면 입력한 글(입력칸이 없으면 빈 글), 취소하면 nil.
    func answer(_ dialog: PageDialog, in tab: Tab) async -> String?
    func files(for parameters: WKOpenPanelParameters, from host: String, in tab: Tab) async -> [URL]?

    /// 이 탭이 여는 새 창이 따를 규칙.
    func rulesForPopup() -> any TabRules
    func didOpen(popup: Tab, from opener: Tab)
    func didClose(_ tab: Tab)
    /// 페이지가 스스로 창을 닫으려 한다.
    func pageDidClose(_ tab: Tab)
}
