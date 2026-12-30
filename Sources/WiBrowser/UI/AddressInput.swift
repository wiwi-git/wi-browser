import Foundation

/// 사용자가 주소창에 쓴 글을 주소, 북마크, 검색의 차례로 바꾼다. `?`로 시작하면 바로 검색한다.
enum AddressInput {
    static func url(from input: String, search: SearchEngine = .google, bookmark: (String) -> URL? = { _ in nil }) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.hasPrefix("?") {
            let words = text.dropFirst().trimmingCharacters(in: .whitespaces)
            if !words.isEmpty { return search.url(for: words) }
        }
        if text.contains("://") {
            guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()), url.host() != nil
            else { return nil }
            return url
        }
        if !text.contains(where: \.isWhitespace), let url = URL(string: "https://" + text), let host = url.host() {
            if host == "localhost" || host.wholeMatch(of: /127\.\d+\.\d+\.\d+/) != nil { return URL(string: "http://" + text) }
            if host.contains("."), !host.hasPrefix("."), !host.hasSuffix(".") { return url }
        }
        return bookmark(text) ?? search.url(for: text)
    }
}
