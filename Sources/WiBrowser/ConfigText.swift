import Foundation
import WiProtocol

/// 다른 앱의 설정 파일에서 우리 항목만 글자 단위로 넣고 뺀다. 나머지 글자는 그대로 둔다.
enum ConfigText {
    static func quoted(_ text: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return String(decoding: (try? encoder.encode(text)) ?? Data("\"\"".utf8), as: UTF8.self)
    }

    private static let unreadable = ToolError("bad_config", "설정 파일의 형식을 이해하지 못해 바꾸지 않았습니다.")

    // MARK: JSON

    private struct Member { var key: String; var start: Int; var value: Range<Int> }

    /// `servers` 안의 `name`을 `value`로 바꾼다. nil이면 지운다.
    static func json(_ text: String, servers: String, name: String, value: String?) throws -> String {
        let source = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "{}\n" : text
        guard var expected = object(source) else { throw unreadable }
        var bytes = Array(source.utf8)
        let root = try members(bytes, at: skipSpace(bytes, 0))
        guard root.items.filter({ $0.key == servers }).count <= 1 else { throw unreadable }

        if let group = root.items.first(where: { $0.key == servers }) {
            guard bytes[group.value.lowerBound] == UInt8(ascii: "{") else { throw unreadable }
            let inner = try members(bytes, at: group.value.lowerBound)
            let old = inner.items.filter { $0.key == name }
            guard old.count <= 1 else { throw unreadable }
            if let value {
                if let old = old.first {
                    bytes.replaceSubrange(old.value, with: value.utf8)
                } else {
                    insert(&bytes, inner, "\(quoted(name)): \(value)", indent: "    ", outer: "  ")
                }
            } else if !old.isEmpty {
                // 우리 항목뿐이었으면 묶음도 함께 지운다.
                if inner.items.count == 1 { remove(&bytes, root, servers) } else { remove(&bytes, inner, name) }
            }
        } else if let value {
            insert(&bytes, root, "\(quoted(servers)): {\n    \(quoted(name)): \(value)\n  }", indent: "  ", outer: "")
        }

        // 결과를 다시 읽어, 우리 항목 말고는 달라진 것이 없는지 확인한다.
        var group = expected[servers] as? [String: Any] ?? [:]
        let had = group[name] != nil
        group[name] = try value.map { try JSONSerialization.jsonObject(with: Data($0.utf8)) }
        if value != nil || had { expected[servers] = group.isEmpty ? nil : group }
        let result = String(decoding: bytes, as: UTF8.self)
        guard let actual = object(result), NSDictionary(dictionary: actual).isEqual(to: expected) else { throw unreadable }
        return result
    }

    static func jsonCommand(_ text: String, servers: String, name: String) -> String? {
        ((object(text)?[servers] as? [String: Any])?[name] as? [String: Any])?["command"] as? String
    }

    private static func object(_ text: String) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }

    private static func insert(
        _ bytes: inout [UInt8], _ object: (items: [Member], open: Int, close: Int), _ member: String, indent: String, outer: String
    ) {
        if object.items.isEmpty {
            bytes.replaceSubrange(object.open + 1..<object.close, with: "\n\(indent)\(member)\n\(outer)".utf8)
        } else {
            bytes.insert(contentsOf: "\n\(indent)\(member),".utf8, at: object.open + 1)
        }
    }

    private static func remove(_ bytes: inout [UInt8], _ object: (items: [Member], open: Int, close: Int), _ key: String) {
        guard let index = object.items.firstIndex(where: { $0.key == key }) else { return }
        let item = object.items[index]
        let before = index == 0 ? object.open + 1 : object.items[index - 1].value.upperBound
        if index + 1 < object.items.count {
            let comma = skipSpace(bytes, item.value.upperBound)
            bytes.removeSubrange((index == 0 ? before : skipSpace(bytes, before) + 1)..<comma + 1)
        } else {
            bytes.removeSubrange(before..<(index == 0 ? object.close : item.value.upperBound))
        }
    }

    private static func skipSpace(_ bytes: [UInt8], _ start: Int) -> Int {
        var i = start
        while i < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[i]) { i += 1 }
        return i
    }

    private static func skipString(_ bytes: [UInt8], _ start: Int) throws -> Int {
        var i = start + 1
        while i < bytes.count {
            if bytes[i] == UInt8(ascii: "\\") { i += 2; continue }
            if bytes[i] == UInt8(ascii: "\"") { return i + 1 }
            i += 1
        }
        throw unreadable
    }

    private static func skipValue(_ bytes: [UInt8], _ start: Int) throws -> Int {
        guard start < bytes.count else { throw unreadable }
        if bytes[start] == UInt8(ascii: "\"") { return try skipString(bytes, start) }
        var i = start, depth = 0
        while i < bytes.count {
            switch bytes[i] {
            case UInt8(ascii: "\""): i = try skipString(bytes, i); continue
            case UInt8(ascii: "{"), UInt8(ascii: "["): depth += 1
            case UInt8(ascii: "}"), UInt8(ascii: "]"):
                if depth == 0 { return i }
                depth -= 1
                if depth == 0 { return i + 1 }
            case UInt8(ascii: ","), 0x20, 0x09, 0x0A, 0x0D: if depth == 0 { return i }
            default: break
            }
            i += 1
        }
        throw unreadable
    }

    private static func members(_ bytes: [UInt8], at open: Int) throws -> (items: [Member], open: Int, close: Int) {
        guard open < bytes.count, bytes[open] == UInt8(ascii: "{") else { throw unreadable }
        var items: [Member] = []
        var i = skipSpace(bytes, open + 1)
        while i < bytes.count, bytes[i] != UInt8(ascii: "}") {
            guard bytes[i] == UInt8(ascii: "\"") else { throw unreadable }
            let end = try skipString(bytes, i)
            guard let key = try? JSONDecoder().decode(String.self, from: Data(bytes[i..<end])) else { throw unreadable }
            let colon = skipSpace(bytes, end)
            guard colon < bytes.count, bytes[colon] == UInt8(ascii: ":") else { throw unreadable }
            let value = skipSpace(bytes, colon + 1)
            let valueEnd = try skipValue(bytes, value)
            items.append(Member(key: key, start: i, value: value..<valueEnd))
            i = skipSpace(bytes, valueEnd)
            if i < bytes.count, bytes[i] == UInt8(ascii: ",") { i = skipSpace(bytes, i + 1) }
        }
        guard i < bytes.count else { throw unreadable }
        return (items, open, i)
    }

    // MARK: TOML

    private static func header(_ name: String) -> String {
        let name = NSRegularExpression.escapedPattern(for: name)
        return "^\\s*\\[\\s*mcp_servers\\s*\\.\\s*(\(name)|\"\(name)\"|'\(name)')\\s*(\\..*)?\\]"
    }
    private static func matches(_ pattern: String, _ line: String) -> Bool {
        line.range(of: pattern, options: .regularExpression) != nil
    }

    /// 우리 표가 차지하는 줄들. 도구별 설정 같은 하위 표도 포함한다.
    private static func block(_ lines: [String], _ name: String) -> [Int] {
        var inside = false
        return lines.indices.filter { index in
            if matches("^\\s*\\[", lines[index]) { inside = matches(header(name), lines[index]) }
            return inside
        }
    }

    /// Codex 설정의 `[mcp_servers.이름]` 표를 넣고 뺀다. `command`가 nil이면 지운다.
    static func toml(_ text: String, name: String, command: String?) throws -> String {
        var lines = text.components(separatedBy: "\n")
        // 표가 아닌 방식으로 적은 설정에 표를 덧붙이면 파일 전체가 깨진다.
        guard !lines.contains(where: { matches("^\\s*mcp_servers\\s*[.=]", $0) }), !text.contains("\"\"\""), !text.contains("'''") else {
            throw ToolError("bad_config", "자동으로 고칠 수 없는 형식이라 바꾸지 않았습니다. `codex mcp add`를 쓰세요.")
        }
        let mine = block(lines, name)
        if let command {
            let line = "command = \(quoted(command))"
            if let index = mine.first(where: { matches("^\\s*command\\s*=", lines[$0]) }) {
                lines[index] = line
                return lines.joined(separator: "\n")
            }
            guard mine.isEmpty else { throw unreadable }
            return text + (text.isEmpty || text.hasSuffix("\n") ? "" : "\n") + "\n[mcp_servers.\(name)]\n\(line)\n"
        }
        guard let first = mine.first, let last = mine.last else { return text }
        let atEnd = last == lines.count - 1
        for index in mine.reversed() { lines.remove(at: index) }
        // 끝에 덧붙였던 표라면, 함께 넣은 빈 줄은 빼고 파일 끝의 줄바꿈은 남긴다.
        if atEnd, first > 0, !lines[first - 1].isEmpty { lines.append("") }
        return lines.joined(separator: "\n")
    }

    static func tomlCommand(_ text: String, name: String) -> String? {
        let lines = text.components(separatedBy: "\n")
        guard let line = block(lines, name).map({ lines[$0] }).first(where: { matches("^\\s*command\\s*=", $0) }),
            let start = line.firstIndex(of: "=")
        else { return nil }
        let value = line[line.index(after: start)...].trimmingCharacters(in: .whitespaces)
        return (try? JSONDecoder().decode(String.self, from: Data(value.utf8))) ?? value
    }
}
