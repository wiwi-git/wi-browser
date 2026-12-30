import Foundation

/// 주소창에 쓴 글과 맞는 페이지.
struct Suggestion: Identifiable, Equatable {
    let url: URL
    let title: String
    let isBookmark: Bool
    /// 고르지 않고 Enter를 눌러도 가는 북마크.
    var isTarget = false
    /// 북마크의 키워드.
    var keyword: String?
    var id: URL { url }

    /// 도메인이 그 글로 시작하는 것, 북마크, 자주 연 것, 최근에 연 것 순으로 고른다.
    @MainActor
    static func find(_ text: String, history: History, bookmarks: Bookmarks, uses: Preferences.Values = .init(), limit: Int = 6) -> [Suggestion] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return [] }
        // Enter를 누르면 갈 북마크는 제안을 꺼도, 이름에 그 말이 없어도 맨 앞에 보인다.
        let target: URL? = if case .words(let words) = AddressInput(text) { bookmarks.named(words)?.url } else { nil }
        let saved = bookmarks.items.filter { $0.url == target || uses.suggestsBookmarks && ($0.matches(query) || $0.keyword?.hasPrefix(query) == true) }
        let savedURLs = Set(saved.map(\.url))
        let counts = Dictionary(history.visits.map { ($0.url, $0.count) }) { first, _ in first }
        var found = saved.map { Suggestion(url: $0.url, title: $0.name, isBookmark: true, isTarget: $0.url == target, keyword: $0.keyword) }
        for visit in history.visits where uses.suggestsHistory && !savedURLs.contains(visit.url) && visit.matches(query) {
            found.append(Suggestion(url: visit.url, title: visit.title, isBookmark: false))
        }
        func rank(_ item: Suggestion) -> (Int, Int, Int, Int) {
            let host = item.url.host()?.lowercased() ?? ""
            let starts = host.hasPrefix(query) || host.hasPrefix("www." + query)
            return (item.url == target ? 1 : 0, starts ? 1 : 0, item.isBookmark ? 1 : 0, counts[item.url] ?? 0)
        }
        // 순위가 같으면 앞에 있던 것, 곧 최근 것을 먼저 둔다.
        let ranked = found.enumerated().map { (offset: $0.offset, item: $0.element, rank: rank($0.element)) }
        let sorted = ranked.sorted { $0.rank == $1.rank ? $0.offset < $1.offset : $0.rank > $1.rank }
        return sorted.prefix(limit).map(\.item)
    }
}
