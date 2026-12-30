import Foundation
import Testing
import WiProtocol

@testable import WiBrowser

/// 밀린 보안 업데이트 알림. 피드는 직접 지은 것으로 본다.
extension BrowserTests {
    private func mac(_ page: String = "https://support.apple.com/en-us/3") -> String {
        """
        {"OSVersions": [
          {"OSVersion": "Next 27", "SecurityReleases": [{"ProductVersion": "27.9", "CVEs": {"CVE-2026-9999": {}}}]},
          {"OSVersion": "Tahoe 26", "SecurityReleases": [
            {"ProductVersion": "26.7.10", "SecurityInfo": "\(page)", "CVEs": {"CVE-2026-0003": {}, "<b>x</b>": {}}, "ActivelyExploitedCVEs": []},
            {"ProductVersion": "26.7.9", "CVEs": {"CVE-2026-0002": {"InKEV": true}, "CVE-2026-0003": {}}, "ActivelyExploitedCVEs": ["CVE-2026-0002"]},
            {"ProductVersion": "26.7.4", "CVEs": {"CVE-2026-0001": {}}, "ActivelyExploitedCVEs": ["CVE-2026-0001"]}]}]}
        """
    }
    private var safari: String {
        """
        {"AppVersions": [{"AppVersion": "Safari 27", "SecurityReleases": [
          {"ProductVersion": "27.8", "Advisory": {"AvailableFor": "macOS Next"}, "CVEs": {"CVE-2026-0009": {}}},
          {"ProductVersion": "27.3.1", "Advisory": {"AvailableFor": "macOS Sequoia and macOS Tahoe"}, "CVEs": {"CVE-2026-0005": {}}}]}]}
        """
    }
    private func make(_ versions: [SecurityUpdates.Product: String]) -> SecurityUpdates {
        let security = SecurityUpdates(paths: paths), feed = Data(mac().utf8), other = Data(safari.utf8)
        security.installed = { versions }
        security.download = { $0 == SecurityUpdates.feeds[.macOS] ? feed : other }
        return security
    }

    @Test func 이_맥에_설치할_수_있는_보안_업데이트만_알린다() async throws {
        let security = make([.macOS: "26.7.4", .safari: "26.6.2"])
        await security.checkIfDue()
        // 건너뛴 버전에서 고친 것까지 세고, 이미 설치한 것과 다른 macOS의 것은 세지 않는다.
        let page = URL(string: "https://support.apple.com/en-us/3")
        #expect(security.shown == [
            .init(product: .macOS, installed: "26.7.4", latest: "26.7.10", fixes: 2, exploited: ["CVE-2026-0002"], page: page),
            .init(product: .safari, installed: "26.6.2", latest: "27.3.1", fixes: 1, exploited: [], page: nil),
        ])
        #expect(security.isExploited)
        // 업데이트를 마치면 피드를 다시 받지 않아도 사라진다.
        security.download = { _ in throw URLError(.notConnectedToInternet) }
        security.installed = { [.macOS: "26.7.10", .safari: "27.3.1"] }
        await security.checkIfDue()
        #expect(security.shown.isEmpty && security.answer == nil)
    }

    @Test func 보안_알림을_미루면_새_업데이트나_때가_되어야_다시_알린다() async throws {
        let versions: [SecurityUpdates.Product: String] = [.macOS: "26.7.4", .safari: "27.3.1"]
        let first = make(versions)
        await first.checkIfDue()
        #expect(first.shown.count == 1)
        first.later()
        #expect(first.shown.isEmpty)
        // 앱을 다시 켜도 미룬 것이 이어진다. 하루 안에는 다시 받지도 않는다.
        let next = make(versions), start = Date.now
        next.download = { _ in throw URLError(.notConnectedToInternet) }
        await next.checkIfDue()
        #expect(next.shown.isEmpty && next.pending.count == 1)
        // 실제 공격에 쓰인 것은 하루 뒤에 다시 알린다. 받지 못해도 받아 둔 것으로 알린다.
        next.now = { start.addingTimeInterval(25 * 3600) }
        await next.checkIfDue()
        #expect(next.shown.count == 1)
        // 미룬 사이에 더 새로운 것이 나오면 바로 알린다.
        next.later()
        #expect(next.shown.isEmpty)
        let feed = Data(mac().replacing("26.7.10", with: "26.7.11").utf8), other = Data(safari.utf8)
        next.download = { $0 == SecurityUpdates.feeds[.macOS] ? feed : other }
        next.now = { start.addingTimeInterval(26 * 3600) }
        await next.checkIfDue()
        #expect(next.shown.map(\.latest) == ["26.7.11"])
    }

    @Test func 직접_확인하면_답하고_이상한_피드는_믿지_않는다() async throws {
        let security = make([.macOS: "26.7.10", .safari: "27.3.1"])
        await security.checkNow()
        #expect(security.answer == "밀린 것이 없습니다(macOS 26.7.10, Safari 27.3.1). wi browser 앱의 새 버전은 확인하지 않습니다.")
        security.download = { _ in Data("<html>".utf8) }
        await security.checkNow()
        #expect(security.answer?.hasPrefix("확인하지 못했습니다.") == true)
        // 피드에 없는 macOS면 최신이라고 하지 않는다.
        let unknown = make([.macOS: "28.0", .safari: "28.0"])
        await unknown.checkNow()
        #expect(unknown.answer?.contains("확인하지 못했습니다") == true)
        // Apple이 아닌 주소는 열지 않는다.
        let found = try await SecurityUpdates.releases(macOS: Data(mac("https://support.apple.com.evil.example/").utf8), safari: Data(safari.utf8), system: "26")
        #expect(found.allSatisfy { $0.page == nil } && found.count == 4)
        #expect(!SecurityUpdates.isNewer("26.7.0", than: "26.7") && SecurityUpdates.isNewer("26.10", than: "26.9.9"))
    }
}
