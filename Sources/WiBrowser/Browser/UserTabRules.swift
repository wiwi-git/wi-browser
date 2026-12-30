import AppKit
import WebKit

/// 사용자가 연 탭. 보통의 브라우저처럼 사용자에게 직접 묻는다.
final class UserTabRules: TabRules {
    private weak var store: TabStore?

    init(store: TabStore) { self.store = store }

    let belongsToUser = true
    let isUsersTab = true
    let order = 0
    let usesCertificateExceptions = true
    let opensLinksInNewTab = true
    let allowsExtensionPages = true
    let mediaPermission = WKPermissionDecision.prompt

    func allows(_ url: URL, isPage: Bool) -> Bool { true }
    func allowsResubmission() -> Bool { true }

    /// mailto: 같은 다른 앱의 주소는 사용자가 직접 눌렀을 때만 넘긴다.
    func openExternally(_ url: URL, clicked: Bool) {
        let scheme = url.scheme?.lowercased()
        if clicked, scheme != "file", scheme != "javascript" { NSWorkspace.shared.open(url) }
    }

    func allowsDownload(_ name: String, from host: String) async -> Bool { true }
    func downloadBegan() {}
    func didStart(_ download: DownloadItem) {}

    func credential(for challenge: URLAuthenticationChallenge, in tab: Tab) async -> URLCredential? {
        guard let window = show(tab) else { return nil }
        return await Dialogs.credential(for: challenge, in: window)
    }

    func answer(_ dialog: PageDialog, in tab: Tab) async -> String? {
        guard let window = show(tab) else { return nil }
        let (buttons, input): ([String], String?) = switch dialog.kind {
        case .alert: (["확인"], nil)
        case .confirm: (["확인", "취소"], nil)
        case .prompt(let text): (["확인", "취소"], text)
        }
        return await Dialogs.message(dialog.message, from: dialog.host, buttons: buttons, input: input, in: window)
    }

    func files(for parameters: WKOpenPanelParameters, from host: String, in tab: Tab) async -> [URL]? {
        guard let window = tab.webView.window else { return nil }
        return await store?.pickFiles(parameters, window)
    }

    func rulesForPopup() -> any TabRules { self }
    func didOpen(popup: Tab, from opener: Tab) {
        if store?.selected === opener { store?.select(popup) }
    }
    func didClose(_ tab: Tab) {}
    /// 로그인 창처럼 페이지가 닫은 것은 다시 열 목록에 넣지 않는다.
    func pageDidClose(_ tab: Tab) { store?.close(tab, remembers: false) }

    /// 어느 탭이 묻는지 보이게 그 탭을 앞에 둔다.
    private func show(_ tab: Tab) -> NSWindow? {
        guard let window = tab.webView.window else { return nil }
        if store?.selected !== tab { store?.select(tab) }
        return window
    }
}
