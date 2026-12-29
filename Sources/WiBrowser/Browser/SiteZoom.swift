import WebKit
import WiProtocol

/// 사이트마다 사용자가 정한 확대 배율. 기본 배율인 사이트는 남기지 않는다.
@MainActor
final class SiteZoom {
    static let range = 0.5...3.0
    private var zooms: [String: Double]
    private let file: PrivateFile<[String: Double]>

    init(paths: AppPaths) {
        file = PrivateFile(path: paths.siteZoom, paths: paths)
        zooms = (file.read() ?? [:]).filter { Self.range.contains($0.value) }
    }

    func zoom(for url: URL?) -> Double { Self.site(url).flatMap { zooms[$0] } ?? 1 }

    /// 같은 사이트를 연 다른 탭도 함께 바꾼다.
    func set(_ zoom: Double, in tab: Tab, of tabs: [Tab]) {
        // 조금씩 곱하고 나눈 오차로 1이 되지 못한 것도 기본 배율이다.
        let zoom = abs(zoom - 1) < 0.01 ? 1 : min(max(zoom, Self.range.lowerBound), Self.range.upperBound)
        tab.webView.pageZoom = zoom
        // AI의 탭은 그때만 바꾼다. 사용자의 설정이 아니다.
        guard tab.rules.belongsToUser, let site = Self.site(tab.webView.url) else { return }
        zooms[site] = zoom == 1 ? nil : zoom
        file.write(zooms)
        for other in tabs where other.rules.belongsToUser && Self.site(other.webView.url) == site { other.webView.pageZoom = zoom }
    }

    private static func site(_ url: URL?) -> String? {
        guard url?.recordable != nil, let host = url?.host()?.lowercased() else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
