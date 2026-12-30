import Foundation

/// 다른 브라우저의 북마크를 읽는다. 사용자가 고른 것만 읽고, 그쪽 파일은 바꾸지 않는다.
enum BookmarkImport {
    struct Item {
        var url: URL
        var title: String
        var folder: [String]
        var keyword: String?
        init(_ url: URL, _ title: String, _ folder: [String], keyword: String? = nil) { 
            (self.url, self.title, self.folder) = (url, title, folder)
            // 검색어를 끼우는 주소(%s)는 그대로 열 수 없다. `URL`은 %를 %25로 바꾸기도 한다.
            let address = url.absoluteString.lowercased()
            self.keyword = address.contains("%s") || address.contains("%25s") ? nil : keyword
        }
    }
    /// 이보다 깊은 폴더의 것은 그 위 폴더에 넣는다.
    static let deepest = 12
    /// 다른 브라우저의 프로필 하나.
    struct Source: Identifiable, Equatable {
        let name: String
        /// 계정에 동기화한 북마크는 다른 파일에 있다.
        let files: [URL]
        var id: URL { files[0] }
    }

    private static let chromiums = [
        ("Chrome", "Google/Chrome"), ("Edge", "Microsoft Edge"), ("Brave", "BraveSoftware/Brave-Browser"), ("Arc", "Arc/User Data"),
        ("웨일", "Naver/Whale"), ("Vivaldi", "Vivaldi"), ("Dia", "Dia/User Data"), ("Comet", "Comet"),
        ("BrowserOS neo", "BrowserClaw"), ("BrowserOS", "BrowserOS"),
    ]

    /// 이 맥에 북마크가 있는 브라우저. 이름을 붙이려고 프로필의 이름만 읽는다.
    static func sources(in support: URL = .applicationSupportDirectory) -> [Source] {
        FirefoxBookmarks.sources(in: support) + chromiums.flatMap { name, path -> [Source] in
            let root = support.appending(path: path)
            let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            let titles = profileNames(root)
            let profiles = folders.sorted { $0.path < $1.path }.compactMap { folder in
                let files = ["Bookmarks", "AccountBookmarks"].map { folder.appending(path: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
                return files.isEmpty ? nil : (folder: folder.lastPathComponent, files: files)
            }
            return profiles.map { profile in
                Source(name: profiles.count == 1 ? name : "\(name) · \(titles[profile.folder] ?? profile.folder)", files: profile.files)
            }
        }
    }
    private static func profileNames(_ root: URL) -> [String: String] {
        struct State: Decodable {
            struct Profiles: Decodable { let info_cache: [String: Info] }
            struct Info: Decodable { let name: String? }
            let profile: Profiles
        }
        let state = (try? Data(contentsOf: root.appending(path: "Local State"))).flatMap { try? JSONDecoder().decode(State.self, from: $0) }
        return state?.profile.info_cache.compactMapValues(\.name) ?? [:]
    }

    /// 큰 파일을 읽는 동안 창이 멈추지 않게 뒤에서 읽는다.
    @concurrent
    static func read(_ files: [URL]) async throws -> [Item] {
        try files.flatMap { file in
            if FirefoxBookmarks.isDatabase(file) { return try FirefoxBookmarks.read(file) }
            guard try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 <= 50_000_000 else { throw CocoaError(.fileReadTooLarge) }
            let data = try Data(contentsOf: file)
            // 크롬의 파일은 JSON이다. 해석하지 못했으면 북마크가 없다고 하지 않고 읽지 못했다고 알린다.
            let first = data.first { !" \n\r\t".utf8.contains($0) }
            return first == UInt8(ascii: "{") ? try chromium(data) : html(String(decoding: data, as: UTF8.self))
        }
    }

    /// 모르는 값이 섞여 있어도 아는 것은 읽는다.
    static func chromium(_ data: Data) throws -> [Item] {
        guard let file = try JSONSerialization.jsonObject(with: data) as? [String: Any], let roots = file["roots"] as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        func items(in node: Any?, _ folder: [String]) -> [Item] {
            guard let node = node as? [String: Any] else { return [] }
            let name = node["name"] as? String ?? ""
            if let url = (node["url"] as? String).flatMap(URL.init(string:)) { return [Item(url, name, folder)] }
            return children(of: node, folder + [name])
        }
        func children(of node: Any?, _ folder: [String]) -> [Item] {
            ((node as? [String: Any])?["children"] as? [Any] ?? []).flatMap { items(in: $0, folder) }
        }
        // 북마크 바에 있던 것이 앞에 온다. 북마크 바 자체는 폴더로 만들지 않는다.
        return ["bookmark_bar", "other", "synced"].flatMap { children(of: roots[$0], []) }
    }

    /// 브라우저가 내보낸 북마크 파일. `<H3>폴더</H3><DL>…</DL>`이 폴더 하나다. 태그가 깨져 있어도 오래 걸리지 않게 앞에서부터 한 번만 훑는다.
    static func html(_ text: String) -> [Item] {
        let bytes = Array(text.utf8), close = UInt8(ascii: ">")
        /// 그 자리에서 시작하는 태그의 이름. 쓰는 것만 알아본다.
        func tag(at start: Int) -> String? {
            guard bytes[start] == UInt8(ascii: "<") else { return nil }
            let name = bytes[(start + 1)..<min(start + 5, bytes.count)].prefix { $0 > 0x20 && $0 != close }
            let text = String(decoding: name, as: UTF8.self).lowercased()
            return ["a", "/a", "h3", "/h3", "dl", "/dl"].contains(text) ? text : nil
        }
        /// 태그 뒤의 글과, 그 글이 끝나는 자리. 닫히지 않은 채 이어지면 앞부분만 쓴다.
        func label(from start: Int) -> (text: String, stop: Int) {
            var stop = start
            while stop < bytes.count, tag(at: stop) == nil { stop += 1 }
            let text = String(decoding: bytes[start..<min(stop, start + 1000)], as: UTF8.self)
            let plain = text.contains("<") ? String(text.replacing(/<[^>]*>/, with: "")) : text
            return (unescape(plain).trimmingCharacters(in: .whitespacesAndNewlines), stop)
        }
        /// 태그가 끝나는 자리. `="…"` 안의 `>`는 건너뛴다. 닫히지 않은 따옴표가 한 번 나오면 그 뒤로는 따옴표를 보지 않는다.
        var minds = true
        func end(from start: Int) -> Int? {
            var quote: UInt8?, last: UInt8 = 0, index = start
            while minds, index < bytes.count {
                let byte = bytes[index]
                if let open = quote {
                    if byte == open { quote = nil }
                } else if byte == close {
                    return index
                } else if last == UInt8(ascii: "="), byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") {
                    quote = byte
                }
                if byte > 0x20 { last = byte }
                index += 1
            }
            minds = false
            return bytes[start...].firstIndex(of: close)
        }
        var found: [Item] = [], index = 0
        /// 지금 있는 폴더, 그리고 열려 있는 목록마다 폴더를 하나 더했는지. 닫히지 않은 목록이 많아도 북마크마다 길어지지 않는다.
        var folder: [String] = [], opened: [Bool] = [], next = ""
        while index < bytes.count {
            guard let name = tag(at: index) else {
                index += 1
                continue
            }
            guard let end = end(from: index) else { break }
            let whole = String(decoding: bytes[index..<end], as: UTF8.self)
            index = end + 1
            switch name {
            case "a":
                let label = label(from: index)
                if let match = whole.firstMatch(of: /(?i)\shref\s*=\s*(?:"([^"]*)"|'([^']*)')/), let url = URL(string: unescape(String(match.1 ?? match.2 ?? ""))) {
                    // 파이어폭스가 내보낸 키워드. 글을 보내는 것은 주소만으로 열 수 없다.
                    let keyword = whole.contains(/(?i)\spost_data\s*=/) ? nil : whole.firstMatch(of: /(?i)\sshortcuturl\s*=\s*"([^"]*)"/).map { unescape(String($0.1)) }
                    found.append(Item(url, label.text, folder, keyword: keyword))
                }
                index = label.stop
            case "h3":
                let label = label(from: index)
                // 북마크 바와 기타 북마크 자체는 폴더로 만들지 않는다.
                next = whole.contains(/(?i)PERSONAL_TOOLBAR_FOLDER|UNFILED_BOOKMARKS_FOLDER/) ? "" : label.text
                index = label.stop
            case "dl":
                opened.append(!next.isEmpty && folder.count < deepest)
                if opened.last == true { folder.append(next) }
                next = ""
            case "/dl": if opened.popLast() == true { folder.removeLast() }
            default: break
            }
        }
        return found
    }
    private static func unescape(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let names = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " "]
        return text.replacing(/&(#[xX][0-9a-fA-F]{1,6}|#[0-9]{1,7}|[a-z]{2,4});/) { match in
            let body = match.1
            guard body.hasPrefix("#") else { return names[String(body)] ?? String(match.0) }
            let isHex = body.dropFirst().first?.lowercased() == "x"
            let code = UInt32(body.dropFirst(isHex ? 2 : 1), radix: isHex ? 16 : 10)
            return code.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? String(match.0)
        }
    }
}
