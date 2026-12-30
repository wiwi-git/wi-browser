import Foundation
import Observation
import WiProtocol

/// 사용자가 별을 누른 페이지와 그것을 담는 폴더. 최근에 넣은 것이 앞에 온다.
@MainActor @Observable
final class Bookmarks {
    /// 맨 위부터의 이름. 비었으면 폴더에 넣지 않은 것이다. 같은 곳에 같은 이름은 하나뿐이다.
    typealias Folder = [String]

    struct Bookmark: Codable, Identifiable, SavedPage {
        let url: URL
        var title: String
        var folder: Folder = []
        /// 주소창에 치면 바로 가는 짧은 말. 소문자로 두며 하나의 북마크만 쓴다.
        var keyword: String?
        var id: URL { url }
        /// 화면에 보일 이름.
        var name: String { title.isEmpty ? url.host() ?? url.absoluteString : title }
    }
    /// 패널에 보이는 한 줄.
    enum Row: Identifiable {
        case folder(Folder, count: Int)
        case page(Bookmark, depth: Int)
        var id: String {
            switch self {
            case .folder(let folder, _): "폴더 " + folder.joined(separator: "\u{1f}")
            case .page(let page, _): page.url.absoluteString
            }
        }
    }
    struct Added: Equatable {
        /// 새로 넣은 수.
        var new = 0
        /// 전부터 있었는데 이번에 폴더를 찾아 준 수.
        var filed = 0
        /// 전부터 있었는데 이번에 키워드를 찾아 준 수.
        var keyed = 0
        /// 이미 쓰는 것이거나 쓸 수 없는 말이어서 가져오지 못한 키워드의 수.
        var refused = 0
    }

    fileprivate struct Contents: Codable {
        var items: [Bookmark] = []
        /// 빈 것까지 모두. 보이는 차례대로 있다.
        var folders: [Folder] = []

        /// 위의 폴더까지 함께 만든다.
        mutating func include(_ added: [Folder]) {
            var known = Set(folders)
            for folder in added where !known.contains(folder) {
                for length in stride(from: 1, through: folder.count, by: 1) {
                    let part = Array(folder.prefix(length))
                    if known.insert(part).inserted { folders.append(part) }
                }
            }
        }
        /// `old`와 그 안의 것을 `new`로 옮긴다. 이미 있는 폴더면 합친다.
        mutating func move(_ old: Folder, to new: Folder) {
            for index in items.indices { items[index].folder = items[index].folder.moved(old, to: new) }
            let all = folders.map { $0.moved(old, to: new) }
            folders = []
            include(all)
        }
    }

    private var contents: Contents
    /// 펼쳐 둔 폴더. 앱을 끄면 잊는다.
    private(set) var opened: Set<Folder> = []
    var items: [Bookmark] { contents.items }
    var folders: [Folder] { contents.folders }
    @ObservationIgnored private let file: PrivateFile<Contents>

    init(paths: AppPaths) {
        file = PrivateFile(path: paths.bookmarks, paths: paths)
        contents = file.read() ?? Contents()
    }

    /// 저장하지 못하면 바꾸지 않은 것으로 한다.
    private func change(_ edit: (inout Contents) -> Void) -> Bool {
        var new = contents
        edit(&new)
        guard file.write(new) else { return false }
        contents = new
        return true
    }

    func contains(_ url: URL?) -> Bool { self[url] != nil }
    subscript(_ url: URL?) -> Bookmark? {
        guard let url = url?.recordable else { return nil }
        return items.first { $0.url == url }
    }

    /// 폴더가 먼저, 그다음 페이지. 찾는 말이 있으면 폴더와 상관없이 맞는 페이지만 보인다.
    func rows(matching query: String = "") -> [Row] {
        guard query.allSatisfy(\.isWhitespace) else { return items.filter { $0.matches(query) || $0.keyword?.contains(query.lowercased()) == true }.map { .page($0, depth: 0) } }
        let pages = Dictionary(grouping: items, by: \.folder), inside = Dictionary(grouping: folders) { Folder($0.dropLast()) }
        func rows(in folder: Folder) -> [Row] {
            (inside[folder] ?? []).flatMap { child -> [Row] in
                [.folder(child, count: (pages[child] ?? []).count + (inside[child] ?? []).count)] + (opened.contains(child) ? rows(in: child) : [])
            } + (pages[folder] ?? []).map { .page($0, depth: folder.count) }
        }
        return rows(in: [])
    }

    /// 주소창에 친 말이 가리키는 북마크. 키워드가 먼저고, 없으면 이름이 똑같은 것이 하나뿐일 때 그것이다.
    func named(_ text: String) -> Bookmark? {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping.lowercased()
        guard !name.isEmpty else { return nil }
        if let found = items.first(where: { $0.keyword == name }) { return found }
        let same = items.filter { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping.lowercased() == name }
        return same.count == 1 ? same[0] : nil
    }

    // MARK: 페이지

    /// 없으면 넣고, 있으면 뺀다.
    @discardableResult
    func toggle(_ url: URL, title: String) -> Bool { contains(url) ? remove(url) : put(url, title: title, in: []) }

    /// `folder`에 넣는다. 이미 있으면 옮긴다.
    @discardableResult
    func put(_ url: URL, title: String, in folder: Folder) -> Bool {
        guard let url = url.recordable else { return false }
        return change { new in
            new.include([folder])
            if let index = new.items.firstIndex(where: { $0.url == url }) {
                new.items[index].folder = folder
            } else {
                new.items.insert(Bookmark(url: url, title: title, folder: folder), at: 0)
            }
        }
    }

    @discardableResult
    func rename(_ url: URL, _ title: String) -> Bool {
        change { new in
            if let index = new.items.firstIndex(where: { $0.url == url }) { new.items[index].title = title }
        }
    }

    /// nil이면 키워드를 뺀다. 쓸 수 있는 말인지는 `keyword(from:)`으로, 남이 쓰는지는 `named(_:)`로 먼저 본다.
    @discardableResult
    func setKeyword(_ url: URL, _ keyword: String?) -> Bool {
        change { new in
            guard let index = new.items.firstIndex(where: { $0.url == url }) else { return }
            if let keyword { for other in new.items.indices where new.items[other].keyword == keyword { new.items[other].keyword = nil } }
            new.items[index].keyword = keyword
        }
    }
    /// 주소로 읽히거나 띄어 쓴 말은 키워드가 될 수 없다.
    nonisolated static func keyword(from text: String) -> String? {
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping.lowercased()
        let isPlain = !word.contains { $0.isWhitespace || "./:?#%".contains($0) }
        return !word.isEmpty && word.count <= 50 && word != "localhost" && isPlain ? word : nil
    }

    @discardableResult
    func remove(_ url: URL) -> Bool {
        guard let url = url.recordable else { return false }
        return change { $0.items.removeAll { $0.url == url } }
    }

    /// 다른 브라우저에서 가져온 것을 폴더째 뒤에 붙인다. 이미 있는 주소는 그대로 두되, 폴더에 넣지 않은 것이면 폴더를 찾아 준다.
    /// 저장하지 못하면 nil이다.
    func add(_ imported: [BookmarkImport.Item]) -> Added? {
        var added = Added()
        var new = contents
        var known = Dictionary(new.items.enumerated().map { ($1.url, $0) }, uniquingKeysWith: { first, _ in first })
        var taken = Set(new.items.compactMap(\.keyword))
        for item in imported {
            guard let url = item.url.recordable else { continue }
            // 아주 깊은 곳의 것은 그 위 폴더에, 앞 100자가 같은 이름은 한 폴더에 모인다.
            let folder = Array(item.folder.map(\.folderName).filter { !$0.isEmpty }.prefix(BookmarkImport.deepest))
            // 이미 정한 키워드는 바꾸지 않는다.
            let wanted = item.keyword.map { Self.keyword(from: $0) ?? "" }
            let keyword = wanted.flatMap { $0.isEmpty || taken.contains($0) ? nil : $0 }
            if let wanted, keyword == nil, wanted.isEmpty || known[url].map({ new.items[$0].keyword }) != wanted { added.refused += 1 }
            if let index = known[url] {
                if let keyword, new.items[index].keyword == nil {
                    new.items[index].keyword = keyword
                    taken.insert(keyword)
                    if index < items.count { added.keyed += 1 }
                }
                guard new.items[index].folder.isEmpty, !folder.isEmpty else { continue }
                new.items[index].folder = folder
                // 이번에 넣은 것이 또 나온 것이면 세지 않는다.
                if index < items.count { added.filed += 1 }
            } else {
                known[url] = new.items.count
                new.items.append(Bookmark(url: url, title: item.title, folder: folder, keyword: keyword))
                if let keyword { taken.insert(keyword) }
                added.new += 1
            }
        }
        guard added.new + added.filed + added.keyed > 0 else { return added }
        new.include(new.items.map(\.folder))
        guard file.write(new) else { return nil }
        contents = new
        return added
    }

    // MARK: 폴더

    func open(_ folder: Folder, _ isOpen: Bool = true) {
        if isOpen { opened.insert(folder) } else { opened.remove(folder) }
    }

    /// 만든 폴더. 이미 있으면 그것을 준다. 이름이 비었거나 저장하지 못하면 nil이다.
    @discardableResult
    func addFolder(_ name: String, in parent: Folder = []) -> Folder? {
        let folder = parent + [name.folderName]
        guard folder.last != "", change({ $0.include([folder]) }) else { return nil }
        for length in 0..<parent.count { open(Array(parent.prefix(length + 1))) }
        return folder
    }

    /// 이름을 바꾸거나 다른 폴더 안으로 옮긴다. 자기 안으로는 옮길 수 없다.
    @discardableResult
    func move(_ folder: Folder, to new: Folder) -> Bool {
        guard new != folder else { return true }
        guard new.last?.isEmpty == false, !new.starts(with: folder), change({ $0.move(folder, to: new) }) else { return false }
        opened = Set(opened.map { $0.moved(folder, to: new) })
        return true
    }
    @discardableResult
    func rename(_ folder: Folder, _ name: String) -> Bool { move(folder, to: folder.dropLast() + [name.folderName]) }

    /// 폴더만 없애고 안의 것은 위로 꺼낸다.
    @discardableResult
    func dissolve(_ folder: Folder) -> Bool {
        guard change({ $0.move(folder, to: Folder(folder.dropLast())) }) else { return false }
        opened = Set(opened.compactMap { $0 == folder ? nil : $0.moved(folder, to: Folder(folder.dropLast())) })
        return true
    }
    /// 안의 북마크까지 지운다.
    @discardableResult
    func removeAll(in folder: Folder) -> Bool {
        change {
            $0.items.removeAll { $0.folder.starts(with: folder) }
            $0.folders.removeAll { $0.starts(with: folder) }
        }
    }
    /// 안쪽 폴더의 것까지 센 북마크의 수.
    func count(in folder: Folder) -> Int { items.count { $0.folder.starts(with: folder) } }
}

extension Bookmarks.Bookmark {
    private enum Keys: CodingKey { case url, title, folder, keyword }
    /// 폴더나 키워드가 없던 때의 파일도 읽는다.
    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        self.init(
            url: try values.decode(URL.self, forKey: .url), title: try values.decode(String.self, forKey: .title),
            folder: try values.decodeIfPresent([String].self, forKey: .folder) ?? [],
            keyword: try values.decodeIfPresent(String.self, forKey: .keyword).flatMap(Bookmarks.keyword(from:)))
    }
}

extension Bookmarks.Contents {
    private enum Keys: CodingKey { case items, folders }
    /// 예전 파일은 북마크의 목록뿐이다.
    init(from decoder: any Decoder) throws {
        if let items = try? decoder.singleValueContainer().decode([Bookmarks.Bookmark].self) {
            self.init(items: items)
        } else {
            let values = try decoder.container(keyedBy: Keys.self)
            self.init(items: try values.decode([Bookmarks.Bookmark].self, forKey: .items), folders: try values.decode([Bookmarks.Folder].self, forKey: .folders))
        }
        // 손으로 고친 파일이어도 같은 주소는 하나만, 폴더는 빠짐없이 둔다. 폴더가 없으면 목록에 보이지 않는다.
        var known: Set<URL> = []
        items.removeAll { !known.insert($0.url).inserted }
        include(items.map(\.folder))
    }
}

private extension Bookmarks.Folder {
    func moved(_ old: Self, to new: Self) -> Self { starts(with: old) ? new + dropFirst(old.count) : self }
}
private extension String {
    var folderName: String { String(trimmingCharacters(in: .whitespacesAndNewlines).prefix(100)) }
}
