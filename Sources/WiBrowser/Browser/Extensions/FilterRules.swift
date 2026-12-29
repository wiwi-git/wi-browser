import Foundation

/// 내려받은 광고 목록(EasyList, YousList)의 글을 표준 확장이 쓰는 규칙으로 바꾼다. 목록은 저장소에 넣지 않는다. 근거: ADR 0005.
///
/// 옮길 수 없는 규칙(정규식, 응답 바꾸기, 글 내용으로 찾기)은 버린다. 막지 못하는 것이 엉뚱한 것을 막는 것보다 낫다.
struct FilterRules: Sendable {
    /// 도메인 하나만 막는 규칙. 조건이 같은 것끼리 모은다.
    struct Kind: Hashable, Sendable {
        var isException = false
        var domainType: String?
        var types: Set<String> = []
        var excludedTypes: Set<String> = []
        var from: [String] = []
        var notFrom: [String] = []
    }
    /// 옮긴 규칙의 수.
    private(set) var count = 0
    private(set) var hosts: [Kind: [String]] = [:]
    private(set) var patterns: [(filter: String, kind: Kind)] = []
    /// 모든 사이트에서 숨길 것.
    private(set) var selectors: [String] = []
    /// `selectors`를 모두 쓰지 않을 사이트.
    private(set) var unhidden: Set<String> = []
    private(set) var siteSelectors: [String: [String]] = [:]
    /// 사이트마다 숨기지 않을 것.
    private(set) var siteExceptions: [String: Set<String>] = [:]

    init(_ texts: [String]) {
        for line in texts.lazy.flatMap({ $0.split(whereSeparator: \.isNewline) }) {
            if !line.hasPrefix("!"), !line.hasPrefix("[") {
                if let mark = line.firstRange(of: "##") ?? line.firstRange(of: "#@#") ?? line.firstRange(of: "#?#") ?? line.firstRange(of: "#$#") {
                    hide(line, mark)
                } else {
                    block(line)
                }
            }
        }
    }

    // MARK: 숨기기

    private mutating func hide(_ line: Substring, _ mark: Range<Substring.Index>) {
        let selector = String(line[mark.upperBound...]), sites = line[..<mark.lowerBound].split(separator: ",").map(String.init)
        // 숨기는 것 말고 다른 스타일을 쓸 수 있게 하는 글자와, 표준에 없는 문법은 받지 않는다.
        guard !selector.contains(where: { "{}".contains($0) }), !selector.contains("/*"), !selector.hasSuffix("\\"), !selector.contains(":has-text("), !selector.contains(":-abp-") else { return }
        switch line[mark] {
        case "##":
            count += 1
            let included = sites.filter { !$0.hasPrefix("~") }
            // `~a.com##칸`은 a.com만 빼고 모든 사이트에서 숨긴다.
            if included.isEmpty { selectors.append(selector) }
            for site in included where Self.isHost(site) { siteSelectors[site, default: []].append(selector) }
            for site in sites where site.hasPrefix("~") { siteExceptions[String(site.dropFirst()), default: []].insert(selector) }
        case "#@#":
            for site in sites where Self.isHost(site) { siteExceptions[site, default: []].insert(selector) }
        default: break
        }
    }

    // MARK: 막기

    private static let types = [
        "script": "script", "image": "image", "stylesheet": "stylesheet", "subdocument": "sub_frame", "xmlhttprequest": "xmlhttprequest",
        "media": "media", "font": "font", "websocket": "websocket", "ping": "ping", "other": "other", "object": "other",
    ]
    static let allTypes = Set(types.values)

    private mutating func block(_ line: Substring) {
        var kind = Kind(), rule = line, hidesGeneric = false
        if rule.hasPrefix("@@") {
            kind.isException = true
            rule = rule.dropFirst(2)
        }
        if let mark = rule.lastIndex(of: "$"), !rule[mark...].contains("/") {
            for option in rule[rule.index(after: mark)...].split(separator: ",") {
                switch option {
                case "third-party": kind.domainType = "thirdParty"
                case "~third-party": kind.domainType = "firstParty"
                case "generichide", "elemhide": hidesGeneric = true
                // 바깥 페이지는 막지 않는다. 다른 조건이 있으면 그것만 쓴다.
                case "document" where !kind.isException, "match-case": break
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
        if hidesGeneric {
            if Self.isHost(host) { unhidden.insert(host) }
            return
        }
        guard rule.count > 3, rule.allSatisfy({ $0.isASCII && $0 != " " }), !(rule.hasPrefix("/") && rule.hasSuffix("/")) else { return }
        count += 1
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
            condition["resourceTypes"] = (kind.types.isEmpty ? Self.allTypes.subtracting(kind.excludedTypes) : kind.types).sorted()
            condition["domainType"] = kind.domainType
            if !kind.from.isEmpty { condition["initiatorDomains"] = kind.from }
            if !kind.notFrom.isEmpty { condition["excludedInitiatorDomains"] = kind.notFrom }
            return [
                "id": first + index, "priority": kind.isException ? 2 : 1,
                "action": ["type": kind.isException ? "allow" : "block"], "condition": condition,
            ]
        }
    }
}
