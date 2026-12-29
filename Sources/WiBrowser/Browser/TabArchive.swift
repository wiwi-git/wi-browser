import Foundation
import WiProtocol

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

/// 탭 목록을 파일에 보관한다.
struct TabArchive {
    let paths: AppPaths

    func read() -> SavedTabs? {
        guard let data = try? Data(contentsOf: URL(filePath: paths.tabs)) else { return nil }
        return try? JSONDecoder().decode(SavedTabs.self, from: data)
    }

    func write(_ saved: SavedTabs) {
        guard let data = try? JSONEncoder().encode(saved), (try? paths.prepare()) != nil else { return }
        try? data.write(to: URL(filePath: paths.tabs), options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: paths.tabs)
    }
}
