import Foundation
import Observation
import WiProtocol

/// 사용자가 별을 누른 페이지. 최근에 넣은 것이 앞에 온다.
@MainActor @Observable
final class Bookmarks {
    struct Bookmark: Codable, Identifiable, SavedPage {
        let url: URL
        let title: String
        var id: URL { url }
    }

    private(set) var items: [Bookmark]
    @ObservationIgnored private let file: PrivateFile<[Bookmark]>

    init(paths: AppPaths) {
        file = PrivateFile(path: paths.bookmarks, paths: paths)
        items = file.read() ?? []
    }

    func contains(_ url: URL?) -> Bool {
        guard let url = url?.recordable else { return false }
        return items.contains { $0.url == url }
    }

    /// 없으면 넣고, 있으면 뺀다.
    func toggle(_ url: URL, title: String) {
        guard let url = url.recordable else { return }
        if contains(url) { return remove(url) }
        items.insert(Bookmark(url: url, title: title), at: 0)
        file.write(items)
    }

    /// 다른 브라우저에서 가져온 것을 뒤에 붙인다. 이미 있는 주소와 웹이 아닌 주소는 뺀다. 넣은 수를 돌려주고, 저장하지 못하면 nil이다.
    func add(_ imported: [BookmarkImport.Item]) -> Int? {
        var known = Set(items.map(\.url)), new: [Bookmark] = []
        for item in imported {
            if let url = item.url.recordable, known.insert(url).inserted { new.append(Bookmark(url: url, title: item.title)) }
        }
        guard !new.isEmpty else { return 0 }
        guard file.write(items + new) else { return nil }
        items += new
        return new.count
    }

    func remove(_ url: URL) {
        items.removeAll { $0.url == url }
        file.write(items)
    }
}
