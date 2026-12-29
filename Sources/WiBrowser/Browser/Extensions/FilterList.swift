import Foundation
import Observation
import WiProtocol

/// 내려받을 광고 목록과, 라이선스에 따라 밝힐 출처.
struct FilterSource: Sendable, Identifiable {
    let id: String
    let name: String
    let url: URL
    let author: String
    let home: String
    let license: String
    let licensePage: String
    /// 규칙이 이보다 적으면 목록이 아니라 안내 페이지 같은 것을 받은 것으로 본다.
    let minimum: Int

    static let all = [
        easyList("easylist", "EasyList (공통, 영어)", "https://easylist.to/easylist/easylist.txt", minimum: 10_000),
        FilterSource(
            id: "youslist", name: "한국 (YousList)", url: URL(string: "https://raw.githubusercontent.com/yous/YousList/master/youslist.txt")!,
            author: "yous", home: "https://github.com/yous/YousList",
            license: "CC BY 4.0", licensePage: "https://creativecommons.org/licenses/by/4.0/", minimum: 1_000),
        FilterSource(
            id: "japan", name: "일본 (AdGuard Japanese)", url: URL(string: "https://filters.adtidy.org/extension/ublock/filters/7.txt")!,
            author: "AdGuard", home: "https://github.com/AdguardTeam/AdguardFilters",
            license: "GPL v3", licensePage: "https://github.com/AdguardTeam/AdguardFilters/blob/master/LICENSE", minimum: 1_000),
        easyList("china", "중국 (EasyList China)", mirror + "easylistchina.txt"),
        easyList("germany", "독일 (EasyList Germany)", "https://easylist.to/easylistgermany/easylistgermany.txt"),
        FilterSource(
            id: "france", name: "프랑스 (Liste FR)", url: URL(string: mirror + "liste_fr.txt")!,
            author: "Liste FR", home: "https://forums.lanik.us/viewforum.php?f=91",
            license: "CC BY-SA 3.0", licensePage: "https://creativecommons.org/licenses/by-sa/3.0/", minimum: 1_000),
        easyList("spain", "스페인, 중남미 (EasyList Spanish)", mirror + "easylistspanish.txt"),
        easyList("portugal", "브라질, 포르투갈 (EasyList Portuguese)", mirror + "easylistportuguese.txt"),
        easyList("italy", "이탈리아 (EasyList Italy)", mirror + "easylistitaly.txt"),
        FilterSource(
            id: "russia", name: "러시아, 우크라이나 (RU AdList)", url: URL(string: mirror + "ruadlist.txt")!,
            author: "RU AdList", home: "https://forums.lanik.us/viewforum.php?f=102",
            license: "CC BY 3.0", licensePage: "https://creativecommons.org/licenses/by/3.0/", minimum: 1_000),
    ]
    private static let mirror = "https://easylist-downloads.adblockplus.org/"

    /// EasyList와, 머리글에 같은 라이선스를 적은 나라별 목록.
    private static func easyList(_ id: String, _ name: String, _ url: String, minimum: Int = 1_000) -> FilterSource {
        FilterSource(
            id: id, name: name, url: URL(string: url)!, author: "The EasyList authors", home: "https://easylist.to/",
            license: "GPL v3 이상 또는 CC BY-SA 3.0", licensePage: "https://easylist.to/pages/licence.html", minimum: minimum)
    }
}

/// 내려받은 목록 하나. 받은 글을 그대로 보관하고, 낡으면 새로 받는다.
@MainActor @Observable
final class FilterList: Identifiable {
    /// 바꿀 때마다 WebKit이 규칙을 준비하는 몇 초 동안 광고가 보일 수 있어, 목록이 권하는 하루보다 길게 두고 함께 받는다.
    private static let lifetime: TimeInterval = 4 * 24 * 3600

    let source: FilterSource
    /// 사용자가 이 목록을 쓰는지. `AdBlockUpdater.setList`로 바꾼다.
    private(set) var isEnabled: Bool
    private(set) var date: Date?
    private(set) var problem: String?
    @ObservationIgnored let path: String
    @ObservationIgnored var download: @Sendable (URL) async throws -> Data = FilterList.fetch
    @ObservationIgnored var minimum: Int
    @ObservationIgnored private let paths: AppPaths

    init(_ source: FilterSource, isEnabled: Bool, paths: AppPaths) {
        self.source = source
        self.isEnabled = isEnabled
        self.paths = paths
        minimum = source.minimum
        path = paths.filterList(source.id)
        date = Self.modified(path)
    }

    var isStale: Bool { isOlder(than: Self.lifetime) }
    /// 다른 목록이 낡아 새로 받을 때 함께 받을 만한지. 받는 날을 맞춰 규칙을 바꾸는 횟수를 줄인다.
    var canJoin: Bool { isOlder(than: 24 * 3600) }
    private func isOlder(than age: TimeInterval) -> Bool { date.map { Date.now.timeIntervalSince($0) > age } ?? true }

    func use(_ isEnabled: Bool) { self.isEnabled = isEnabled }

    /// 새 목록을 받아 보관한다. 받지 못하면 쓰던 것을 그대로 둔다.
    func update() async {
        do {
            let data = try await download(source.url)
            guard try await Self.count(data) >= minimum else { throw ExtensionProblem("받은 파일이 광고 목록이 아닙니다.") }
            try paths.prepare()
            try data.write(to: URL(filePath: path), options: .atomic)
            date = Self.modified(path)
            problem = nil
        } catch {
            problem = "\(source.name) 목록을 받지 못했습니다. \(error.localizedDescription)"
        }
    }

    @concurrent
    private static func count(_ data: Data) async throws -> Int {
        guard let text = String(data: data, encoding: .utf8), text.prefix(20).contains("[Adblock") else { return 0 }
        return FilterRules([text]).count
    }

    private static func modified(_ path: String) -> Date? {
        try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
    }

    /// 쿠키나 앱의 정보를 보내지 않는다.
    @concurrent
    private static func fetch(_ source: URL) async throws -> Data {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: source, timeoutInterval: 60)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url?.scheme == "https", data.count < 20_000_000 else {
            throw ExtensionProblem("서버가 목록을 주지 않았습니다.")
        }
        return data
    }
}
