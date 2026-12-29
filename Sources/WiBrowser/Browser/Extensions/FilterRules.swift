import Foundation

/// 내려받은 광고 목록의 글을 표준 확장이 쓰는 규칙으로 바꾼다. 목록은 저장소에 넣지 않는다. 근거: ADR 0005.
///
/// 옮길 수 없는 규칙(정규식, 응답 바꾸기, 글 내용으로 찾기)은 버린다. 막지 못하는 것이 엉뚱한 것을 막는 것보다 낫다.
struct FilterRules: Sendable {
    /// 규칙이 걸리는 조건. 조건이 같은 도메인 규칙은 하나로 모은다.
    struct Condition: Hashable, Sendable {
        var isException = false
        var domainType: String?
        var types: Set<String> = []
        var excludedTypes: Set<String> = []
        var from: [String] = []
        var notFrom: [String] = []
        var matchesCase = false
        /// 이 주소의 페이지에서는 아무것도 막지 않는다.
        var allowsPage = false
    }
    /// 막거나 숨기는 규칙 가운데 옮긴 것의 수. 예외는 세지 않는다.
    private(set) var count = 0
    private(set) var hosts: [Condition: [String]] = [:]
    private(set) var patterns: [(filter: String, kind: Condition)] = []
    /// 모든 사이트에서 숨길 것.
    private(set) var selectors: [String] = []
    /// `selectors`를 모두 쓰지 않을 사이트.
    private(set) var withoutCommon: Set<String> = []
    /// 아무것도 숨기지 않을 사이트.
    private(set) var withoutHiding: Set<String> = []
    private(set) var siteSelectors: [String: [String]] = [:]
    /// 사이트마다 숨기지 않을 것.
    private(set) var siteExceptions: [String: Set<String>] = [:]

    init(_ texts: [String]) {
        for line in texts.lazy.flatMap({ $0.split(whereSeparator: \.isNewline) }) {
            if !line.hasPrefix("!"), !line.hasPrefix("[") {
                if let mark = Self.hidingMark(in: line) {
                    hide(line, mark)
                } else {
                    block(line)
                }
            }
        }
    }

    // MARK: 숨기기

    /// 광고 차단기들이 따로 만든 문법. 브라우저가 모른다.
    private static let unsupported = [
        ":has-text(", ":-abp-", ":contains(", ":upward(", ":remove(", ":style(", ":matches-", ":xpath(", ":nth-ancestor(", ":watch-attr(", ":min-text-length(", ":others(",
    ]

    /// 가장 앞에 있는 표시. `a.com#@##id`는 `##`가 아니라 예외인 `#@#`다.
    private static func hidingMark(in line: Substring) -> Range<Substring.Index>? {
        var rest = line
        while let start = rest.firstIndex(of: "#") {
            rest = line[start...]
            if let mark = ["##", "#@#", "#?#", "#$#"].first(where: rest.hasPrefix) { return start..<line.index(start, offsetBy: mark.count) }
            rest = rest.dropFirst()
        }
        return nil
    }

    /// 괄호나 따옴표가 닫히지 않은 선택자는 스타일시트의 다음 규칙까지 망가뜨린다.
    private static func isBalanced(_ selector: String) -> Bool {
        var open: [Character] = [], quote: Character?, isEscaped = false
        for letter in selector {
            if isEscaped { isEscaped = false } else if letter == "\\" { isEscaped = true } else if let mark = quote {
                if letter == mark { quote = nil }
            } else {
                switch letter {
                case "\"", "'": quote = letter
                case "(": open.append(")")
                case "[": open.append("]")
                case ")", "]": if open.popLast() != letter { return false }
                default: break
                }
            }
        }
        return open.isEmpty && quote == nil && !isEscaped
    }

    private mutating func hide(_ line: Substring, _ mark: Range<Substring.Index>) {
        let selector = String(line[mark.upperBound...]), sites = line[..<mark.lowerBound].split(separator: ",").map(String.init)
        // 숨기는 것 말고 다른 스타일을 쓸 수 있게 하는 글자와, 표준에 없는 문법은 받지 않는다.
        guard !selector.contains(where: { "{}".contains($0) }), !selector.contains("/*"), Self.isBalanced(selector),
            !selector.hasPrefix("+js("), !selector.hasPrefix("^"), !Self.unsupported.contains(where: selector.contains)
        else { return }
        switch line[mark] {
        case "##":
            let included = sites.filter { !$0.hasPrefix("~") }, excluded = sites.filter { $0.hasPrefix("~") }.map { String($0.dropFirst()) }
            // 빼 달라는 사이트를 못 알아들으면 그곳에서도 숨기게 된다. 규칙을 버린다.
            guard excluded.allSatisfy(Self.isHost), included.isEmpty || included.contains(where: Self.isHost) else { return }
            count += 1
            // `~a.com##칸`은 a.com만 빼고 모든 사이트에서 숨긴다.
            if included.isEmpty { selectors.append(selector) }
            for site in included where Self.isHost(site) { siteSelectors[site, default: []].append(selector) }
            for site in excluded { siteExceptions[site, default: []].insert(selector) }
        case "#@#":
            for site in sites where Self.isHost(site) { siteExceptions[site, default: []].insert(selector) }
        default: break
        }
    }

    // MARK: 막기

    private static let types = [
        "script": "script", "image": "image", "stylesheet": "stylesheet", "subdocument": "sub_frame", "xmlhttprequest": "xmlhttprequest",
        "xhr": "xmlhttprequest", "css": "stylesheet", "frame": "sub_frame",
        "media": "media", "font": "font", "websocket": "websocket", "ping": "ping", "other": "other", "object": "other",
    ]
    static let allTypes = Set(types.values)

    private mutating func block(_ line: Substring) {
        var kind = Condition(), rule = line, hidesNothing = false, hidesOnlySites = false, isPageOnly = false
        if rule.hasPrefix("@@") {
            kind.isException = true
            rule = rule.dropFirst(2)
        }
        if let mark = rule.lastIndex(of: "$"), !rule[mark...].contains("/") {
            for option in rule[rule.index(after: mark)...].split(separator: ",") {
                switch option {
                case "third-party", "3p": kind.domainType = "thirdParty"
                case "~third-party", "1p", "~3p": kind.domainType = "firstParty"
                case "generichide", "ghide": hidesOnlySites = true
                case "elemhide", "ehide": hidesNothing = true
                case "genericblock", "gblock": break
                case "document" where kind.isException, "doc" where kind.isException: kind.allowsPage = true
                // 바깥 페이지는 막지 않는다. 다른 종류도 적혀 있으면 그것만 쓴다.
                case "document", "doc", "popup": isPageOnly = true
                case "all" where !kind.isException, "important": break
                case "match-case": kind.matchesCase = true
                case _ where option.hasPrefix("domain="):
                    for site in option.dropFirst(7).split(separator: "|").map(String.init) {
                        // 못 옮기는 사이트를 빼면 조건이 사라져 모든 사이트에 걸린다. 규칙을 버린다.
                        guard Self.isHost(site.hasPrefix("~") ? String(site.dropFirst()) : site) else { return }
                        if site.hasPrefix("~") { kind.notFrom.append(String(site.dropFirst())) } else { kind.from.append(site) }
                    }
                default:
                    if let type = Self.types[String(option)] { kind.types.insert(type) }
                    else if option.hasPrefix("~"), let type = Self.types[String(option.dropFirst())] { kind.excludedTypes.insert(type) }
                    else { return }
                }
            }
            rule = rule[..<mark]
        }
        let host = rule.hasPrefix("||") ? String(rule.dropFirst(2).prefix { !"/^*?:".contains($0) }) : ""
        if kind.isException, hidesNothing || hidesOnlySites || kind.allowsPage {
            let sites = Self.isHost(host) ? [host] : kind.from
            if hidesOnlySites { withoutCommon.formUnion(sites) } else { withoutHiding.formUnion(sites) }
            guard kind.allowsPage else { return }
        }
        guard !isPageOnly || !kind.types.isEmpty else { return }
        guard rule.count > 3, rule.allSatisfy({ $0.isASCII && $0 != " " }), !(rule.hasPrefix("/") && rule.hasSuffix("/")) else { return }
        if !kind.isException { count += 1 }
        if rule == "||\(host)^", Self.isHost(host) { hosts[kind, default: []].append(host) } else { patterns.append((String(rule), kind)) }
    }

    private static func isHost(_ text: String) -> Bool {
        text.contains(".") && !text.hasPrefix(".") && !text.hasSuffix(".")
            && text.utf8.allSatisfy { ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 45 || $0 == 46 }
    }

    // MARK: 표준 확장의 규칙

    /// `first`부터 번호를 붙인 declarativeNetRequest 규칙.
    func rules(from first: Int) -> [[String: Any]] {
        let filters = hosts.map { (["requestDomains": $0.value] as [String: Any], $0.key) } + patterns.map { (["urlFilter": $0.filter], $0.kind) }
        return filters.enumerated().map { index, item in
            var condition = item.0
            let kind = item.1
            let types = kind.allowsPage ? kind.types.intersection(["sub_frame"]).union(["main_frame"]) : kind.types
            condition["resourceTypes"] = (types.isEmpty ? Self.allTypes.subtracting(kind.excludedTypes) : types).sorted()
            condition["domainType"] = kind.domainType
            if condition["urlFilter"] != nil { condition["isUrlFilterCaseSensitive"] = kind.matchesCase }
            if !kind.from.isEmpty { condition["initiatorDomains"] = kind.from }
            if !kind.notFrom.isEmpty { condition["excludedInitiatorDomains"] = kind.notFrom }
            return [
                "id": first + index, "priority": kind.isException ? 2 : 1,
                "action": ["type": kind.allowsPage ? "allowAllRequests" : kind.isException ? "allow" : "block"], "condition": condition,
            ]
        }
    }
}
