import Foundation
import Observation
import WiProtocol

/// 사이트별 권한과, 항상 허용한 AI 프로그램. 이 맥의 파일에만 저장한다.
@MainActor @Observable
final class SitePermissions {
    enum Level: String, Codable, CaseIterable {
        case block, read, act
        var label: String {
            switch self {
            case .block: "차단"
            case .read: "읽기"
            case .act: "조작"
            }
        }
    }
    private struct Saved: Codable {
        var sites: [String: Level] = [:]
        var clients: Set<String> = []
    }
    private var saved: Saved
    @ObservationIgnored private let paths: AppPaths

    init(paths: AppPaths) {
        self.paths = paths
        saved = (try? Data(contentsOf: URL(filePath: paths.permissions)))
            .flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

    var sites: [(host: String, level: Level)] { saved.sites.sorted { $0.key < $1.key }.map { ($0.key, $0.value) } }
    var clients: [String] { saved.clients.sorted() }

    static func normalize(_ host: String) -> String {
        var host = host.lowercased()
        while host.hasSuffix(".") { host.removeLast() }
        return host
    }

    /// 정한 적 없는 사이트는 읽기만 된다. 차단은 하위 도메인까지, 조작 허용은 정확히 그 도메인에만 적용한다.
    func level(_ host: String) -> Level {
        let host = Self.normalize(host)
        if let exact = saved.sites[host] { return exact }
        return saved.sites.contains { $0.value == .block && host.hasSuffix("." + $0.key) } ? .block : .read
    }

    func set(_ host: String, _ level: Level?) {
        let host = Self.normalize(host)
        guard !host.isEmpty else { return }
        saved.sites[host] = level
        save()
    }
    func setClient(_ name: String, allowed: Bool) {
        if allowed { saved.clients.insert(name) } else { saved.clients.remove(name) }
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(saved), (try? paths.prepare()) != nil else { return }
        try? data.write(to: URL(filePath: paths.permissions), options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: paths.permissions)
    }
}
