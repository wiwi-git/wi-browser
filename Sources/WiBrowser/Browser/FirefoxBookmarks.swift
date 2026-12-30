import Foundation
import SQLite3

/// 파이어폭스의 북마크. 방문 기록과 같은 파일(`places.sqlite`)에 있지만 북마크만 읽는다.
enum FirefoxBookmarks {
    /// 이 맥의 파이어폭스 프로필. 지금 쓰는 것이 앞에 온다.
    static func sources(in support: URL) -> [BookmarkImport.Source] {
        let root = support.appending(path: "Firefox")
        guard let text = try? String(contentsOf: root.appending(path: "profiles.ini"), encoding: .utf8) else { return [] }
        var profiles: [(name: String, path: String)] = [], used: [String] = []
        for section in text.split(separator: "[").map({ $0.split(whereSeparator: \.isNewline) }) {
            let values = Dictionary(section.dropFirst().compactMap { line -> (String, String)? in
                let pair = line.split(separator: "=", maxSplits: 1)
                return pair.count == 2 ? (String(pair[0]), String(pair[1])) : nil
            }) { $1 }
            if section.first?.hasPrefix("Install") == true, let path = values["Default"] { used.append(path) }
            if section.first?.hasPrefix("Profile") == true, let path = values["Path"] { profiles.append((values["Name"] ?? path, path)) }
        }
        let found = profiles.compactMap { profile -> (name: String, file: URL, isUsed: Bool)? in
            let folder = profile.path.hasPrefix("/") ? URL(filePath: profile.path) : root.appending(path: profile.path)
            let file = folder.appending(path: "places.sqlite")
            return FileManager.default.fileExists(atPath: file.path) ? (profile.name, file, used.contains(profile.path)) : nil
        }
        return (found.filter(\.isUsed) + found.filter { !$0.isUsed }).map { profile in
            .init(name: found.count == 1 || profile.isUsed && used.count == 1 ? "Firefox" : "Firefox · \(profile.name)", files: [profile.file])
        }
    }

    static func isDatabase(_ file: URL) -> Bool { file.pathExtension == "sqlite" }

    /// 파이어폭스가 켜져 있으면 파일이 잠겨 있고 최근 것은 `-wal`에 있다. 둘을 함께 베껴서 읽고 지운다.
    static func read(_ file: URL) throws -> [BookmarkImport.Item] {
        let files = FileManager.default, folder = files.temporaryDirectory.appending(path: "wi-import-" + UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: folder) }
        let copy = folder.appending(path: "places.sqlite")
        try files.copyItem(at: file, to: copy)
        let log = URL(filePath: file.path + "-wal")
        if files.fileExists(atPath: log.path) { try files.copyItem(at: log, to: URL(filePath: copy.path + "-wal")) }

        var database: OpaquePointer?, statement: OpaquePointer?
        defer {
            sqlite3_finalize(statement)
            sqlite3_close(database)
        }
        guard sqlite3_open_v2(copy.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
            sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK
        else { throw CocoaError(.fileReadCorruptFile) }
        var items: [BookmarkImport.Item] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                guard let address = sqlite3_column_text(statement, 0), let url = URL(string: String(cString: address)) else { continue }
                items.append((url, sqlite3_column_text(statement, 1).map { String(cString: $0) } ?? ""))
            case SQLITE_DONE: return items
            default: throw CocoaError(.fileReadCorruptFile)
            }
        }
    }

    /// 도구 모음에 있던 것부터, 보이던 차례대로. 태그는 같은 주소가 또 나오므로 뺀다.
    private static let query = """
        WITH RECURSIVE tree(id, place) AS (
          SELECT id, CASE guid WHEN 'toolbar_____' THEN '0' WHEN 'menu________' THEN '1' WHEN 'unfiled_____' THEN '2' ELSE '3' END
          FROM moz_bookmarks WHERE guid IN ('toolbar_____', 'menu________', 'unfiled_____', 'mobile______')
          UNION SELECT b.id, tree.place || printf('/%08d', b.position) FROM moz_bookmarks b JOIN tree ON b.parent = tree.id
          LIMIT 200000)
        SELECT p.url, b.title FROM tree JOIN moz_bookmarks b ON b.id = tree.id JOIN moz_places p ON p.id = b.fk
        WHERE b.type = 1 ORDER BY tree.place
        """
}
