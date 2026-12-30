import AppKit
import Observation
import WiProtocol

/// macOS와 Safari의 보안 업데이트가 밀렸는지 본다. 이 앱의 웹 엔진은 macOS의 WebKit이라 앱을 새로 설치해도 고쳐지지 않는다.
///
/// 맥 관리자들이 Apple의 발표를 모아 두는 SOFA 피드를 받아 이 맥의 버전과 견준다. 이 맥의 버전은 보내지 않는다.
@MainActor @Observable
final class SecurityUpdates {
    enum Product: String, Codable, CaseIterable { case macOS, safari = "Safari" }
    /// 피드에서 이 맥에 설치할 수 있는 것만 추린 것.
    struct Release: Codable, Equatable {
        var product: Product
        var version: String
        var fixes: Set<String>
        /// 고치기 전에 실제 공격에 쓰인 것.
        var exploited: Set<String>
        var page: URL?
    }
    /// 설치할 업데이트 하나. 건너뛴 버전에서 고친 것까지 센다.
    struct Pending: Equatable, Identifiable {
        var product: Product
        var installed: String
        var latest: String
        var fixes: Int
        var exploited: [String]
        var page: URL?
        var id: Product { product }
    }
    private struct Saved: Codable {
        var checked: Date
        var system: String
        var releases: [Release]
        /// "나중에"를 누른 업데이트와, 다시 알릴 때.
        var hidden: String?
        var hiddenUntil: Date?
    }

    private(set) var pending: [Pending] = []
    private(set) var isChecking = false
    /// 사용자가 직접 확인했을 때, 밀린 것이 없거나 확인하지 못했다는 답.
    private(set) var answer: String?
    /// 알릴 것. "나중에"를 누른 동안에는 비어 있다.
    private(set) var shown: [Pending] = []
    /// 마지막으로 받아 온 때. 한 번도 받지 못했으면 nil.
    var lastChecked: Date? { saved?.checked }
    var isExploited: Bool { shown.contains { !$0.exploited.isEmpty } }

    @ObservationIgnored var download: @Sendable (URL) async throws -> Data = PlainDownload.fetch
    @ObservationIgnored var installed: () -> [Product: String] = SecurityUpdates.installedVersions
    @ObservationIgnored var now: () -> Date = { .now }
    @ObservationIgnored private let file: PrivateFile<Saved>
    @ObservationIgnored private var saved: Saved?
    @ObservationIgnored private var watching: Task<Void, Never>?

    nonisolated static let feeds: [Product: URL] = [
        .macOS: URL(string: "https://sofafeed.macadmins.io/v2/macos_data_feed.json")!,
        .safari: URL(string: "https://sofafeed.macadmins.io/v2/safari_data_feed.json")!,
    ]

    init(paths: AppPaths) {
        file = PrivateFile(path: paths.securityUpdates, paths: paths)
        saved = file.read()
    }

    /// 하루 한 번 확인한다. 받지 못하면 여섯 시간 뒤에 다시 한다.
    func start() {
        guard watching == nil else { return }
        watching = Task { [weak self] in
            while !Task.isCancelled {
                await self?.checkIfDue()
                try? await Task.sleep(for: .seconds(6 * 3600))
            }
        }
    }

    func checkIfDue() async {
        // 업데이트를 마쳤으면 피드를 받기 전에도 알림을 거둔다.
        compare()
        if saved.map({ now().timeIntervalSince($0.checked) > 24 * 3600 || $0.system != system }) ?? true { _ = await fetch() }
    }

    /// 사용자가 설정에서 확인한다. 미뤄 둔 것도 다시 보여준다.
    func checkNow() async {
        answer = nil
        saved?.hidden = nil
        let problem = await fetch()
        compare()
        if let problem {
            answer = "확인하지 못했습니다. \(problem)"
        } else if pending.isEmpty {
            let versions = installed()
            answer = "밀린 것이 없습니다(" + Product.allCases.compactMap { product in versions[product].map { "\(product.rawValue) \($0)" } }.joined(separator: ", ") + "). wi browser 앱의 새 버전은 확인하지 않습니다."
        }
    }

    func dismissAnswer() { answer = nil }

    /// 실제 공격에 쓰인 문제가 있으면 하루, 아니면 일주일 뒤에 다시 알린다. 더 새로운 업데이트가 나오면 바로 알린다.
    func later() {
        saved?.hidden = key
        saved?.hiddenUntil = now().addingTimeInterval((isExploited ? 1 : 7) * 24 * 3600)
        if let saved { file.write(saved) }
        compare()
    }

    /// 업데이트는 macOS가 설치한다. 앱은 그 화면만 연다.
    func openSoftwareUpdate() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension")!)
    }

    // MARK: 받기와 견주기

    /// macOS의 큰 번호. 바뀌면 받아 둔 것이 맞지 않는다.
    private var system: String { installed()[.macOS].map(Self.major) ?? "" }
    private var key: String { pending.map { "\($0.product.rawValue) \($0.latest)" }.joined(separator: ", ") }
    private static func major(_ version: String) -> String { String(version.prefix { $0 != "." }) }

    /// 받지 못한 이유를 돌려준다.
    private func fetch() async -> String? {
        guard !isChecking else { return "이미 확인하고 있습니다." }
        isChecking = true
        defer { isChecking = false }
        do {
            async let mac = download(Self.feeds[.macOS]!), safari = download(Self.feeds[.safari]!)
            let system = system, releases = try await Self.releases(macOS: mac, safari: safari, system: system)
            let new = Saved(checked: now(), system: system, releases: releases, hidden: saved?.hidden, hiddenUntil: saved?.hiddenUntil)
            saved = new
            file.write(new)
            compare()
            return nil
        } catch { return error.localizedDescription }
    }

    private func compare() {
        guard let saved, saved.system == system else { return (pending, shown) = ([], []) }
        pending = Self.pending(saved.releases, installed: installed())
        let isHidden = saved.hidden == key && saved.hiddenUntil.map { now() < $0 } == true
        shown = isHidden ? [] : pending
    }

    static func pending(_ releases: [Release], installed: [Product: String]) -> [Pending] {
        Product.allCases.compactMap { product in
            guard let mine = installed[product] else { return nil }
            let newer = releases.filter { $0.product == product && isNewer($0.version, than: mine) }
            guard let latest = newer.max(by: { isNewer($1.version, than: $0.version) }) else { return nil }
            return Pending(
                product: product, installed: mine, latest: latest.version, fixes: Set(newer.flatMap(\.fixes)).count,
                exploited: Set(newer.flatMap(\.exploited)).sorted(), page: latest.page)
        }
    }

    /// `26.7`과 `26.7.0`은 같다.
    static func isNewer(_ a: String, than b: String) -> Bool {
        let a = a.split(separator: ".").map { Int($0) ?? 0 }, b = b.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(a.count, b.count) {
            let (x, y) = (index < a.count ? a[index] : 0, index < b.count ? b[index] : 0)
            if x != y { return x > y }
        }
        return false
    }

    /// 돌고 있는 앱에 든 값은 업데이트한 뒤에도 그대로라, 파일을 읽는다.
    nonisolated private static func installedVersions() -> [Product: String] {
        func version(_ path: String, _ key: String) -> String? { NSDictionary(contentsOfFile: path)?[key] as? String }
        var found: [Product: String] = [:]
        found[.macOS] = version("/System/Library/CoreServices/SystemVersion.plist", "ProductVersion")
        found[.safari] = version("/Applications/Safari.app/Contents/Info.plist", "CFBundleShortVersionString")
        return found
    }
}

// MARK: - 피드 읽기

extension SecurityUpdates {
    private struct Feed: Decodable {
        struct Group: Decodable {
            var OSVersion: String?
            var SecurityReleases: [Entry]
        }
        struct Entry: Decodable {
            struct Advisory: Decodable { var AvailableFor: String? }
            struct Detail: Decodable {}
            var ProductVersion: String
            var SecurityInfo: String?
            var Advisory: Advisory?
            var CVEs: [String: Detail]?
            var ActivelyExploitedCVEs: [String]?
        }
        var OSVersions: [Group]?
        var AppVersions: [Group]?
    }
    struct Unreadable: LocalizedError { var errorDescription: String? { "피드의 형식이 바뀌었거나 이 macOS가 들어 있지 않습니다." } }

    /// 피드가 변조돼도 화면에 엉뚱한 글이나 주소가 나오지 않게, 모양이 맞는 것만 쓴다.
    @concurrent
    static func releases(macOS: Data, safari: Data, system: String) async throws -> [Release] {
        func release(_ product: Product, _ entry: Feed.Entry) -> Release? {
            guard entry.ProductVersion.wholeMatch(of: /\d{1,3}(\.\d{1,3}){0,3}/) != nil else { return nil }
            func known(_ names: some Sequence<String>) -> Set<String> { Set(names.filter { $0.wholeMatch(of: /CVE-\d{4}-\d{4,7}/) != nil }) }
            let page = entry.SecurityInfo.flatMap(URL.init).flatMap { $0.scheme == "https" && $0.host() == "support.apple.com" ? $0 : nil }
            return Release(product: product, version: entry.ProductVersion, fixes: known((entry.CVEs ?? [:]).keys), exploited: known(entry.ActivelyExploitedCVEs ?? []), page: page)
        }
        let systems = try JSONDecoder().decode(Feed.self, from: macOS).OSVersions ?? [], apps = try JSONDecoder().decode(Feed.self, from: safari).AppVersions ?? []
        // "Tahoe 26"에서 이름과 번호를 얻는다. Safari의 업데이트는 이름으로 어느 macOS의 것인지 적는다.
        guard let mine = systems.first(where: { $0.OSVersion?.split(separator: " ").last.map(String.init) == system }), !mine.SecurityReleases.isEmpty, !apps.isEmpty,
            let name = mine.OSVersion?.split(separator: " ").dropLast().joined(separator: " "), !name.isEmpty
        else { throw Unreadable() }
        return mine.SecurityReleases.compactMap { release(.macOS, $0) }
            + apps.flatMap(\.SecurityReleases).filter { $0.Advisory?.AvailableFor?.contains("macOS \(name)") == true }.compactMap { release(.safari, $0) }
    }
}
