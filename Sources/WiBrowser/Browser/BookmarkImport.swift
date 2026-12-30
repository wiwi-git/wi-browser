import Foundation

/// 다른 브라우저의 북마크를 읽는다. 사용자가 고른 것만 읽고, 그쪽 파일은 바꾸지 않는다.
enum BookmarkImport {
    typealias Item = (url: URL, title: String)
    /// 크롬과 같은 형식을 쓰는 브라우저의 프로필 하나.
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
        func items(in node: Any?) -> [Item] {
            guard let node = node as? [String: Any] else { return [] }
            let own = (node["url"] as? String).flatMap(URL.init(string:)).map { [($0, node["name"] as? String ?? "")] } ?? []
            return own + (node["children"] as? [Any] ?? []).flatMap(items)
        }
        // 북마크 바에 있던 것이 앞에 온다.
        return ["bookmark_bar", "other", "synced"].flatMap { items(in: roots[$0]) }
    }

    /// 브라우저가 내보낸 북마크 파일. 형식이 느슨해 링크만 골라 읽는다. 태그가 깨져 있어도 오래 걸리지 않게 앞에서부터 한 번만 훑는다.
    static func html(_ text: String) -> [Item] {
        let bytes = Array(text.utf8), a = UInt8(ascii: "a"), open = UInt8(ascii: "<"), close = UInt8(ascii: ">")
        func at(_ index: Int) -> UInt8 { index < bytes.count ? bytes[index] | 0x20 : 0 }
        /// `<a `로 시작하는지. 빈칸 글자는 0x20을 더해도 `a-z`가 되지 않는다.
        func opensLink(_ index: Int) -> Bool { bytes[index] == open && at(index + 1) == a && index + 2 < bytes.count && bytes[index + 2] <= 0x20 }
        func closesLink(_ index: Int) -> Bool { bytes[index] == open && index + 1 < bytes.count && bytes[index + 1] == UInt8(ascii: "/") && at(index + 2) == a }
        var found: [Item] = [], index = 0
        while index < bytes.count {
            guard opensLink(index) else {
                index += 1
                continue
            }
            guard let end = bytes[index...].firstIndex(of: close) else { break }
            var stop = end + 1
            while stop < bytes.count, !opensLink(stop), !closesLink(stop) { stop += 1 }
            let tag = String(decoding: bytes[index..<end], as: UTF8.self)
            // 제목이 닫히지 않은 채 이어지면 앞부분만 쓴다.
            let title = String(decoding: bytes[(end + 1)..<min(stop, end + 1001)], as: UTF8.self)
            if let match = tag.firstMatch(of: /(?i)\shref\s*=\s*(?:"([^"]*)"|'([^']*)')/), let url = URL(string: unescape(String(match.1 ?? match.2 ?? ""))) {
                found.append((url, unescape(String(title.replacing(/<[^>]*>/, with: ""))).trimmingCharacters(in: .whitespacesAndNewlines)))
            }
            index = stop
        }
        return found
    }
    private static func unescape(_ text: String) -> String {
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
