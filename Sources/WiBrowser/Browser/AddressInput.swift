import Foundation

/// 사용자가 주소창에 쓴 글의 뜻. 주소, 북마크, 검색의 차례로 본다.
enum AddressInput {
    case address(URL)
    /// 북마크의 키워드나 이름일 수 있는 말. 맞는 것이 없으면 검색한다.
    case words(String)
    /// `?`로 시작해 늘 검색할 말.
    case search(String)
    case invalid

    init(_ input: String) {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            self = .invalid
        } else if text.hasPrefix("?"), case let words = text.dropFirst().trimmingCharacters(in: .whitespaces), !words.isEmpty {
            self = .search(words)
        } else if text.contains("://") {
            if let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()), url.host() != nil { self = .address(url) } else { self = .invalid }
        } else {
            self = Self.bareAddress(text).map(Self.address) ?? .words(text)
        }
    }

    /// `https://` 없이 쓴 주소.
    private static func bareAddress(_ text: String) -> URL? {
        guard !text.contains(where: \.isWhitespace), let url = URL(string: "https://" + text), let host = url.host() else { return nil }
        if host == "localhost" || host.wholeMatch(of: /127\.\d+\.\d+\.\d+/) != nil { return URL(string: "http://" + text) }
        return host.contains(".") && !host.hasPrefix(".") && !host.hasSuffix(".") ? url : nil
    }

    static func url(from input: String, search: SearchEngine = .google, bookmark: (String) -> URL? = { _ in nil }) -> URL? {
        switch AddressInput(input) {
        case .address(let url): url
        case .words(let text): bookmark(text) ?? search.url(for: text)
        case .search(let words): search.url(for: words)
        case .invalid: nil
        }
    }
}
