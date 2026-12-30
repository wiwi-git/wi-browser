import Foundation
import SQLite3

/// 파이어폭스의 북마크. 방문 기록과 같은 파일(`places.sqlite`)에 있지만 북마크만 읽는다.
enum FirefoxBookmarks {
    /// 이 맥의 파이어폭스 프로필. 지금 쓰는 것이 앞에 온다.
    static func sources(in support: URL) -> [BookmarkImport.Source] {
        let root = support.appending(path: "Firefox")
        guard let text = try? String(contentsOf: root.appending(path: "profiles.ini"), encoding: .utf8) else { return [] }
        var sections: [(name: String, values: [String: String])] = []
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("[") { sections.append((String(line.dropFirst()), [:])) }
            let pair = line.split(separator: "=", maxSplits: 1)
            if pair.count == 2, !sections.isEmpty { sections[sections.count - 1].values[String(pair[0])] = String(pair[1]) }
        }
        let used = sections.filter { $0.name.hasPrefix("Install") }.compactMap { $0.values["Default"] }
        var profiles = sections.filter { $0.name.hasPrefix("Profile") }.compactMap { section in
            section.values["Path"].map { (name: section.values["Name"] ?? $0, path: $0) }
        }
        // 새 프로필 화면에서 만든 것은 이 파일에 적히지 않는다. 폴더 이름은 `무작위.이름` 꼴이다.
        for folder in ((try? FileManager.default.contentsOfDirectory(atPath: root.appending(path: "Profiles").path)) ?? []).sorted()
        where !profiles.contains(where: { $0.path == "Profiles/" + folder }) {
            profiles.append((folder.split(separator: ".", maxSplits: 1).last.map(String.init) ?? folder, "Profiles/" + folder))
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
        removeLeftovers()
        // 베끼는 사이에 파이어폭스가 파일을 정리했으면 한 번 더 해 본다.
        do { return try readCopy(of: file) } catch { return try readCopy(of: file) }
    }

    private static let prefix = "wi-import-"
    /// 읽다가 앱이 갑자기 꺼지면 사본이 남는다. 방문 기록이 든 파일이라 다음에 읽을 때 치운다.
    static func removeLeftovers(olderThan age: TimeInterval = 600) {
        let files = FileManager.default
        for item in (try? files.contentsOfDirectory(at: files.temporaryDirectory, includingPropertiesForKeys: [.creationDateKey])) ?? []
        where item.lastPathComponent.hasPrefix(prefix) {
            let made = (try? item.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? .now
            if Date.now.timeIntervalSince(made) >= age { try? files.removeItem(at: item) }
        }
    }

    private static func readCopy(of file: URL) throws -> [BookmarkImport.Item] {
        let files = FileManager.default, folder = files.temporaryDirectory.appending(path: prefix + UUID().uuidString)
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
        let keywords = try keywords(in: database)
        var items: [BookmarkImport.Item] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW:
                guard let address = sqlite3_column_text(statement, 0), let url = URL(string: String(cString: address)) else { continue }
                func text(_ column: Int32) -> String { sqlite3_column_text(statement, column).map { String(cString: $0) } ?? "" }
                items.append(.init(url, text(1), text(2).split(separator: "\u{1f}").map(String.init), keyword: keywords[String(cString: address)]))
            case SQLITE_DONE: return items
            default: throw CocoaError(.fileReadCorruptFile)
            }
        }
    }

    /// 주소마다 정한 키워드. 글을 보내는 것은 주소만으로 열 수 없어 뺀다. 표가 없는 옛 파일이면 비어 있다.
    private static func keywords(in database: OpaquePointer?) throws -> [String: String] {
        var statement: OpaquePointer?, found: [String: String] = [:]
        defer { sqlite3_finalize(statement) }
        let query = "SELECT p.url, k.keyword FROM moz_keywords k JOIN moz_places p ON p.id = k.place_id WHERE ifnull(k.post_data, '') = '' ORDER BY k.id DESC"
        // 표나 열이 없으면 SQLITE_ERROR다.
        switch sqlite3_prepare_v2(database, query, -1, &statement, nil) {
        case SQLITE_OK: break
        case SQLITE_ERROR: return [:]
        default: throw CocoaError(.fileReadCorruptFile)
        }
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW {
            if let url = sqlite3_column_text(statement, 0), let keyword = sqlite3_column_text(statement, 1) { found[String(cString: url)] = String(cString: keyword) }
            step = sqlite3_step(statement)
        }
        guard step == SQLITE_DONE else { throw CocoaError(.fileReadCorruptFile) }
        return found
    }

    /// 도구 모음에 있던 것부터, 보이던 차례대로. 폴더의 이름은 글에 쓰지 않는 문자(31)로 잇는다. 태그는 같은 주소가 또 나오므로 뺀다.
    private static let query = """
        WITH RECURSIVE tree(id, place, folder) AS (
          SELECT id, CASE guid WHEN 'toolbar_____' THEN '0' WHEN 'menu________' THEN '1' WHEN 'unfiled_____' THEN '2' ELSE '3' END, ''
          FROM moz_bookmarks WHERE guid IN ('toolbar_____', 'menu________', 'unfiled_____', 'mobile______')
          UNION SELECT b.id, tree.place || printf('/%08d', b.position),
            CASE b.type WHEN 2 THEN tree.folder || ifnull(b.title, '') || char(31) ELSE tree.folder END
          FROM moz_bookmarks b JOIN tree ON b.parent = tree.id
          LIMIT 200000)
        SELECT p.url, b.title, tree.folder FROM tree JOIN moz_bookmarks b ON b.id = tree.id JOIN moz_places p ON p.id = b.fk
        WHERE b.type = 1 ORDER BY tree.place
        """
}
