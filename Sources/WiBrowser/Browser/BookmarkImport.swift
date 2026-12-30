import Foundation

/// 다른 브라우저의 북마크를 읽는다. 사용자가 고른 것만 읽고, 그쪽 파일은 바꾸지 않는다.
enum BookmarkImport {
    typealias Item = (url: URL, title: String)
    /// 크롬과 같은 형식을 쓰는 브라우저의 프로필 하나.
    struct Source: Identifiable, Equatable {
        let name: String
        let file: URL
        var id: URL { file }
    }

    private static let chromiums = [
        ("Chrome", "Google/Chrome"), ("Edge", "Microsoft Edge"), ("Brave", "BraveSoftware/Brave-Browser"), ("Arc", "Arc/User Data"),
        ("웨일", "Naver/Whale"), ("Vivaldi", "Vivaldi"), ("Dia", "Dia/User Data"), ("Comet", "Comet"),
    ]

    /// 이 맥에 북마크가 있는 브라우저. 이름을 붙이려고 프로필의 이름만 읽는다.
    static func sources(in support: URL = .applicationSupportDirectory) -> [Source] {
        chromiums.flatMap { name, path -> [Source] in
            let root = support.appending(path: path)
            let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
            let files = folders.map { $0.appending(path: "Bookmarks") }.filter { FileManager.default.fileExists(atPath: $0.path) }
                .sorted { $0.path < $1.path }
            let titles = profileNames(root)
            return files.map { file in
                let folder = file.deletingLastPathComponent().lastPathComponent
                return Source(name: files.count == 1 ? name : "\(name) · \(titles[folder] ?? folder)", file: file)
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

    static func read(_ file: URL) throws -> [Item] {
        let data = try Data(contentsOf: file)
        return (try? chromium(data)) ?? html(String(decoding: data, as: UTF8.self))
    }

    static func chromium(_ data: Data) throws -> [Item] {
        struct Node: Decodable {
            let name: String?
            let url: String?
            let children: [Node]?
            var items: [Item] {
                (url.flatMap(URL.init).map { [($0, name ?? "")] } ?? []) + (children ?? []).flatMap(\.items)
            }
        }
        struct File: Decodable { let roots: [String: Node] }
        let roots = try JSONDecoder().decode(File.self, from: data).roots
        // 북마크 바에 있던 것이 앞에 온다.
        return ["bookmark_bar", "other", "synced"].flatMap { roots[$0]?.items ?? [] }
    }

    /// 브라우저가 내보낸 북마크 파일. 형식이 느슨해 링크만 골라 읽는다.
    static func html(_ text: String) -> [Item] {
        text.matches(of: /(?is)<a\s[^>]*?href\s*=\s*"([^"]*)"[^>]*>(.*?)<\/a>/).compactMap { match in
            let title = unescape(String(match.2.replacing(/<[^>]*>/, with: ""))).trimmingCharacters(in: .whitespacesAndNewlines)
            return URL(string: unescape(String(match.1))).map { ($0, title) }
        }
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
