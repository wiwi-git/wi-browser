import Foundation

/// 프레임 하나를 읽은 결과. `PageScript`의 `snapshot`이 준다.
struct FrameSnapshot: Decodable, Sendable {
    struct Item: Decodable, Sendable {
        enum Kind: String, Decodable, Sendable { case text = "t", element = "e", frame = "f" }
        let k: Kind
        var n: Int?
        var r: String?
        var s: String?
        var x: String?
        var i: Int?
        var v: Bool
    }
    let token: String
    let path: [Int]?
    var items: [Item]?
    var error: String?
}

struct Snapshot: Sendable {
    struct Line: Sendable, Equatable {
        let text: String
        let inView: Bool
        /// 페이지에 적힌 글과 상태. 앱이 붙인 번호, 역할, 제목과 목록 표시는 뺀다.
        var content: [String] = []
        static func == (a: Line, b: Line) -> Bool { a.text == b.text }
    }
    static let defaultLimit = 8_000
    static let fullLimit = 60_000

    let mainToken: String
    let lines: [Line]
    let elementCount: Int

    /// 프레임별 결과를 문서 순서대로 합친다. `numbers`는 프레임 토큰별 번호다.
    init(main: FrameSnapshot, frames: [FrameSnapshot], numbers: [String: Int]) {
        var lines: [Line] = []
        var elements = 0
        func add(_ frame: FrameSnapshot, prefix: String, indent: String, visible: Bool, depth: Int) {
            for item in frame.items ?? [] {
                let inView = visible && item.v
                switch item.k {
                case .text:
                    lines.append(Line(text: indent + (item.s ?? ""), inView: inView, content: [(item.s ?? "").replacing(/^(#{1,6} |- )/, with: "")]))
                case .element:
                    elements += 1
                    let state = item.x.flatMap { $0.isEmpty ? nil : " " + $0 } ?? ""
                    lines.append(Line(
                        text: "\(indent)[\(prefix)e\(item.n ?? 0)] \(item.r ?? "") \"\(item.s ?? "")\"\(state)", inView: inView,
                        content: [item.s ?? "", state]))
                case .frame:
                    guard depth < 5, let index = item.i, let path = frame.path,
                        let child = frames.first(where: { $0.path == path + [index] }),
                        let number = numbers[child.token], !(child.items ?? []).isEmpty
                    else { continue }
                    lines.append(Line(text: "\(indent)프레임 f\(number)", inView: inView))
                    add(child, prefix: "f\(number)", indent: indent + "  ", visible: inView, depth: depth + 1)
                }
            }
        }
        add(main, prefix: main.path?.isEmpty == false ? "f\(numbers[main.token] ?? 0)" : "", indent: "", visible: true, depth: 0)
        mainToken = main.token
        self.lines = lines
        elementCount = elements
    }

    /// 정규식에 맞는 줄. 긴 글은 찾은 곳의 앞뒤만 남긴다. 시간 안에 끝나지 않으면 nil.
    static func search(_ lines: [Line], _ regex: NSRegularExpression, timeout: Double) -> [Line]? {
        let end = Date.now.addingTimeInterval(timeout)
        var found: [Line] = [], isLate = false
        func match(_ text: String) -> Range<String.Index>? {
            var match: NSRange?
            regex.enumerateMatches(in: text, options: .reportProgress, range: NSRange(text.startIndex..., in: text)) { result, _, stop in
                if let result { match = result.range }
                isLate = Date.now > end
                if match != nil || isLate { stop.pointee = true }
            }
            return match.flatMap { Range($0, in: text) }
        }
        for line in lines {
            for content in line.content {
                if let range = match(content) {
                    // 한 덩어리의 글만 자른다. 요소는 번호와 이름이 함께 있어야 쓸 수 있다.
                    let text = line.content.count == 1 && content.count > 300 ? excerpt(content, around: range) : line.text
                    found.append(Line(text: text, inView: line.inView))
                    break
                }
                if isLate { return nil }
            }
        }
        return found
    }

    private static func excerpt(_ text: String, around range: Range<String.Index>) -> String {
        let start = text.index(range.lowerBound, offsetBy: -120, limitedBy: text.startIndex) ?? text.startIndex
        let end = text.index(range.upperBound, offsetBy: 120, limitedBy: text.endIndex) ?? text.endIndex
        return (start == text.startIndex ? "" : "…") + text[start..<end] + (end == text.endIndex ? "" : "…")
    }

    /// 한도를 넘으면 화면에 보이는 줄을 먼저 남기고, 남은 자리를 앞에서부터 채운다.
    static func fit(_ lines: [Line], limit: Int) -> String {
        let total = lines.reduce(0) { $0 + $1.text.count + 1 }
        guard total > limit else { return lines.map(\.text).joined(separator: "\n") }
        var keep = Set<Int>()
        var used = 0
        for wantVisible in [true, false] {
            for (index, line) in lines.enumerated() where line.inView == wantVisible {
                guard used + line.text.count + 1 <= limit else { break }
                keep.insert(index)
                used += line.text.count + 1
            }
        }
        var out: [String] = []
        var skipped = 0
        func note() {
            if skipped > 0 { out.append("… \(skipped)줄 생략") }
            skipped = 0
        }
        for (index, line) in lines.enumerated() {
            if keep.contains(index) { note(); out.append(line.text) } else { skipped += 1 }
        }
        note()
        out.append("(전체 \(total)자 중 \(used)자만 표시. 보이는 부분을 먼저 실음. scroll로 이동하거나, 글은 read_text로, 전부는 full: true로 읽을 수 있음)")
        return out.joined(separator: "\n")
    }

    /// 이전 스냅샷에서 바뀐 줄만 돌려준다.
    func changes(from old: Snapshot) -> [Line] {
        let diff = lines.difference(from: old.lines)
        let removed = diff.removals.compactMap { change -> Line? in
            if case .remove(_, let line, _) = change { Line(text: "- " + line.text, inView: line.inView) } else { nil }
        }
        let added = diff.insertions.compactMap { change -> Line? in
            if case .insert(_, let line, _) = change { Line(text: "+ " + line.text, inView: line.inView) } else { nil }
        }
        return removed + added
    }
}

/// `e12` 또는 `f1e2`.
struct ElementRef: Equatable {
    let frame: Int?
    let number: Int

    init?(_ text: String) {
        guard let match = text.wholeMatch(of: /(?:f(\d+))?e(\d+)/), let number = Int(match.2) else { return nil }
        self.number = number
        frame = match.1.flatMap { Int($0) }
    }
}
