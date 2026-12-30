import Foundation
import Observation
import WiProtocol

/// 주소창에 쓴 말을 찾을 곳.
enum SearchEngine: String, Codable, CaseIterable, Identifiable {
    case google, naver, daum, bing, duckduckgo
    var id: Self { self }
    var name: String {
        switch self {
        case .google: "Google"
        case .naver: "네이버"
        case .daum: "다음"
        case .bing: "Bing"
        case .duckduckgo: "DuckDuckGo"
        }
    }

    func url(for text: String) -> URL? {
        let (page, key) = switch self {
        case .google: ("https://www.google.com/search", "q")
        case .naver: ("https://search.naver.com/search.naver", "query")
        case .daum: ("https://search.daum.net/search", "q")
        case .bing: ("https://www.bing.com/search", "q")
        case .duckduckgo: ("https://duckduckgo.com/", "q")
        }
        var search = URLComponents(string: page)
        search?.queryItems = [URLQueryItem(name: key, value: text)]
        // 그대로 두면 "c++"의 +가 빈칸으로 읽힌다.
        let query = search?.percentEncodedQuery?.replacing("+", with: "%2B")
        search?.percentEncodedQuery = query
        return search?.url
    }
}

/// 설정 창에서 바꾸는 값. 읽기, 자막, 본문 크게 보기의 설정은 그 기능이 저마다 갖는다.
@MainActor @Observable
final class Preferences {
    enum Appearance: String, Codable, CaseIterable, Identifiable {
        case system, light, dark
        var id: Self { self }
    }
    struct Values: Equatable {
        var search = SearchEngine.google
        var suggestsBookmarks = true
        var suggestsHistory = true
        /// 켤 때 지난 탭 대신 새 탭을 연다. 고정한 탭은 남는다.
        var startsFresh = false
        /// nil이면 "다운로드" 폴더.
        var downloadFolder: String?
        var appearance = Appearance.system
        /// 따로 정하지 않은 사이트의 확대 배율.
        var zoom = 1.0
        var keepsHistory = true
    }
    nonisolated static let zooms = [0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2]

    private(set) var values: Values
    /// 마지막에 바꾼 것을 저장하지 못했다. 앱을 끌 때까지만 쓰인다.
    private(set) var isUnsaved = false
    @ObservationIgnored private let file: PrivateFile<Values>

    init(paths: AppPaths) {
        file = PrivateFile(path: paths.preferences, paths: paths)
        values = file.read() ?? Values()
    }

    func set<Value>(_ key: WritableKeyPath<Values, Value>, _ value: Value) {
        values[keyPath: key] = value
        isUnsaved = !file.write(values)
    }
}

extension Preferences.Values: Codable {
    private enum Keys: CodingKey { case search, suggestsBookmarks, suggestsHistory, startsFresh, downloadFolder, appearance, zoom, keepsHistory }

    /// 모르는 값이나 빠진 값이 있어도 나머지는 지킨다.
    init(from decoder: any Decoder) throws {
        let saved = try decoder.container(keyedBy: Keys.self)
        func read<Value: Decodable>(_ key: Keys, _ value: inout Value) {
            if let found = try? saved.decode(Value.self, forKey: key) { value = found }
        }
        self.init()
        read(.search, &search)
        read(.suggestsBookmarks, &suggestsBookmarks)
        read(.suggestsHistory, &suggestsHistory)
        read(.startsFresh, &startsFresh)
        read(.downloadFolder, &downloadFolder)
        read(.appearance, &appearance)
        read(.zoom, &zoom)
        read(.keepsHistory, &keepsHistory)
        if !Preferences.zooms.contains(zoom) { zoom = 1 }
    }

    func encode(to encoder: any Encoder) throws {
        var saved = encoder.container(keyedBy: Keys.self)
        try saved.encode(search, forKey: .search)
        try saved.encode(suggestsBookmarks, forKey: .suggestsBookmarks)
        try saved.encode(suggestsHistory, forKey: .suggestsHistory)
        try saved.encode(startsFresh, forKey: .startsFresh)
        try saved.encodeIfPresent(downloadFolder, forKey: .downloadFolder)
        try saved.encode(appearance, forKey: .appearance)
        try saved.encode(zoom, forKey: .zoom)
        try saved.encode(keepsHistory, forKey: .keepsHistory)
    }
}
