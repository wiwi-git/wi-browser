import WebKit
import WiProtocol

/// 사이트마다 사용자가 정한 확대 배율. 기본 배율인 사이트는 남기지 않는다.
@MainActor
final class SiteZoom {
    /// 정해 둔 단계로만 옮긴다. 곱하고 나누면 키운 만큼 줄여도 1로 돌아오지 않는다.
    private static let steps = [0.5, 0.67, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3]
    private var zooms: [String: Double]
    /// 기록을 끈 동안 처음 정한 사이트. 앱을 끄면 잊는다.
    private var fleeting: Set<String> = []
    private let file: PrivateFile<[String: Double]>
    private let preferences: Preferences

    init(paths: AppPaths, preferences: Preferences) {
        self.preferences = preferences
        file = PrivateFile(path: paths.siteZoom, paths: paths)
        zooms = (file.read() ?? [:]).filter { (Self.steps.first!...Self.steps.last!).contains($0.value) }
    }

    var isEmpty: Bool { zooms.isEmpty }
    func zoom(for url: URL?) -> Double { Self.site(url).flatMap { zooms[$0] } ?? preferences.values.zoom }
    /// 기본 배율을 바꾼 뒤, 따로 정하지 않은 사이트에 적용한다.
    func refresh(_ tabs: [Tab]) { for tab in tabs where tab.rules.belongsToUser { tab.webView.pageZoom = zoom(for: tab.webView.url) } }

    /// 한 단계 키우거나 줄인다. nil이면 기본 배율로 돌린다. 같은 사이트를 연 다른 탭도 함께 바꾼다.
    func step(_ step: Int?, in tab: Tab, of tabs: [Tab]) {
        // AI의 탭은 늘 1에서 시작한다.
        let now = tab.webView.pageZoom, base = tab.rules.belongsToUser ? preferences.values.zoom : 1
        let zoom = switch step {
        case nil: base
        case .some(1...): Self.steps.first { $0 > now + 0.01 } ?? now
        default: Self.steps.last { $0 < now - 0.01 } ?? now
        }
        tab.webView.pageZoom = zoom
        // AI의 탭은 그때만 바꾼다. 사용자의 설정이 아니다.
        guard tab.rules.belongsToUser, let site = Self.site(tab.webView.url) else { return }
        if preferences.values.keepsHistory { fleeting.remove(site) } else if zooms[site] == nil { fleeting.insert(site) }
        zooms[site] = zoom == base ? nil : zoom
        file.write(zooms.filter { !fleeting.contains($0.key) })
        for other in tabs where other.rules.belongsToUser && Self.site(other.webView.url) == site { other.webView.pageZoom = zoom }
    }

    /// 어느 사이트에 갔는지 드러나므로 방문 기록과 함께 지운다.
    func removeAll() {
        zooms = [:]
        fleeting = []
        file.write(zooms)
    }

    private static func site(_ url: URL?) -> String? {
        if url?.isFileURL == true { return "file:" }
        guard url?.recordable != nil, let host = url?.host()?.lowercased() else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
