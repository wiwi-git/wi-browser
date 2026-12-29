import Foundation

/// 사용자가 주소창에 쓴 글을 주소나 검색으로 바꾼다.
enum AddressInput {
    static func url(from input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.contains("://") {
            guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()), url.host() != nil
            else { return nil }
            return url
        }
        if !text.contains(where: \.isWhitespace), let url = URL(string: "https://" + text), let host = url.host() {
            if host == "localhost" || host.wholeMatch(of: /127\.\d+\.\d+\.\d+/) != nil { return URL(string: "http://" + text) }
            if host.contains("."), !host.hasPrefix("."), !host.hasSuffix(".") { return url }
        }
        var search = URLComponents(string: "https://www.google.com/search")!
        search.queryItems = [URLQueryItem(name: "q", value: text)]
        return search.url
    }
}
