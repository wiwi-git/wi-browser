import Foundation
import Observation
import WiProtocol

/// 내려받은 EasyList. 받은 글을 그대로 보관하고, 낡으면 새로 받는다.
@MainActor @Observable
final class FilterList {
    nonisolated static let source = URL(string: "https://easylist.to/easylist/easylist.txt")!
    /// 목록이 스스로 밝힌 유효 기간.
    private static let lifetime: TimeInterval = 4 * 24 * 3600

    private(set) var date: Date?
    private(set) var isUpdating = false
    private(set) var problem: String?
    @ObservationIgnored let path: String
    @ObservationIgnored var download: @Sendable () async throws -> Data = FilterList.fetch
    /// 이보다 적으면 목록이 아니라 안내 페이지 같은 것을 받은 것으로 본다.
    @ObservationIgnored var minimum = 10_000
    @ObservationIgnored private let paths: AppPaths

    init(paths: AppPaths) {
        self.paths = paths
        path = paths.extensions + "-easylist.txt"
        date = Self.modified(path)
    }

    var isStale: Bool { date.map { Date.now.timeIntervalSince($0) > Self.lifetime } ?? true }

    /// 새 목록을 받아 보관한다. 받지 못하면 쓰던 것을 그대로 둔다.
    func update() async -> Bool {
        guard !isUpdating else { return false }
        isUpdating = true
        defer { isUpdating = false }
        do {
            let data = try await download()
            guard try await Self.count(data) >= minimum else { throw ExtensionPackage.Problem("받은 파일이 광고 목록이 아닙니다.") }
            try paths.prepare()
            try data.write(to: URL(filePath: path), options: .atomic)
            date = Self.modified(path)
            problem = nil
            return true
        } catch {
            problem = "목록을 받지 못했습니다. \(error.localizedDescription)"
            return false
        }
    }

    @concurrent
    private static func count(_ data: Data) async throws -> Int {
        guard let text = String(data: data, encoding: .utf8), text.hasPrefix("[Adblock") else { return 0 }
        return EasyList(text).count
    }

    private static func modified(_ path: String) -> Date? {
        try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
    }

    /// 쿠키나 앱의 정보를 보내지 않는다.
    @concurrent
    private static func fetch() async throws -> Data {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: source, timeoutInterval: 60)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url?.scheme == "https", data.count < 20_000_000 else {
            throw ExtensionPackage.Problem("서버가 목록을 주지 않았습니다.")
        }
        return data
    }
}
