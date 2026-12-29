import Foundation
import Observation
import WiProtocol

/// 이름과 주소로 찾을 수 있는 웹페이지.
protocol SavedPage {
    var url: URL { get }
    var title: String { get }
}

extension SavedPage {
    func matches(_ query: String) -> Bool { query.matches(anyOf: [title, url.absoluteString]) }
}

extension String {
    /// 검색어로 볼 때, 띄어 쓴 말이 저마다 어느 글에든 들어 있는지.
    func matches(anyOf texts: [String]) -> Bool {
        split(whereSeparator: \.isWhitespace).allSatisfy { word in texts.contains { $0.localizedCaseInsensitiveContains(word) } }
    }
}

extension URL {
    /// 암호화하지 않아 중간에서 엿보거나 바꿀 수 있는 주소. 이 맥 안의 서버는 밖으로 나가지 않으므로 뺀다.
    var isUnencrypted: Bool {
        guard scheme?.lowercased() == "http", let host = host()?.lowercased() else { return false }
        return !(["localhost", "127.0.0.1", "::1", "[::1]"].contains(host) || host.hasSuffix(".localhost"))
    }

    /// 기록해도 되는 주소. 웹 주소만 받고, 주소에 든 이름과 비밀번호는 뺀다.
    var recordable: URL? {
        guard ["http", "https"].contains(scheme?.lowercased()), host() != nil,
            var parts = URLComponents(url: self, resolvingAgainstBaseURL: false)
        else { return nil }
        parts.user = nil
        parts.password = nil
        return parts.url
    }
}

/// 사용자가 연 페이지의 기록. 최근 것이 앞에 온다. AI가 연 페이지는 넣지 않는다.
@MainActor @Observable
final class History {
    struct Visit: Codable, Identifiable, SavedPage {
        let url: URL
        var title: String
        var last: Date
        var count: Int
        var id: URL { url }
    }

    static let limit = 5000
    private(set) var visits: [Visit]
    @ObservationIgnored private let file: PrivateFile<[Visit]>
    @ObservationIgnored private var isChanged = false

    init(paths: AppPaths) {
        file = PrivateFile(path: paths.history, paths: paths)
        visits = file.read() ?? []
    }

    func record(_ url: URL, title: String, at date: Date = .now) {
        guard let url = url.recordable else { return }
        var visit = Visit(url: url, title: title, last: date, count: 1)
        if let index = visits.firstIndex(where: { $0.url == url }) {
            let old = visits.remove(at: index)
            visit.count = old.count + 1
            if title.isEmpty { visit.title = old.title }
        }
        visits.insert(visit, at: 0)
        if visits.count > Self.limit { visits.removeLast(visits.count - Self.limit) }
        isChanged = true
    }

    /// 제목은 페이지를 연 뒤에 정해지거나 바뀐다.
    func retitle(_ url: URL, _ title: String) {
        guard !title.isEmpty, let url = url.recordable, let index = visits.firstIndex(where: { $0.url == url }),
            visits[index].title != title
        else { return }
        visits[index].title = title
        isChanged = true
    }

    func remove(_ url: URL) {
        visits.removeAll { $0.url == url }
        isChanged = true
        save()
    }

    func removeAll() {
        visits = []
        isChanged = true
        save()
    }

    func save() {
        if isChanged, file.write(visits) { isChanged = false }
    }
}
