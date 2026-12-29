import Foundation
import WiProtocol

enum FindTool: Tool {
    static let name = "find"
    private static let limit = 50

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        let tab = try call.tab(), pattern = try call.required("pattern")
        guard !pattern.isEmpty, let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
            throw ToolError("bad_arguments", "정규식을 이해하지 못했습니다. 특수 문자를 그대로 찾으려면 앞에 \\를 붙이세요.")
        }
        call.note(pattern)
        let (snapshot, settled) = try await PageReader.settle(tab.page, timeout: 5)
        // 처음 읽는 문서일 때만 기준으로 삼는다. AI가 보지 못한 변화가 다음 비교에서 빠지지 않게 한다.
        if tab.page.lastSnapshot?.mainToken != snapshot.mainToken { tab.page.lastSnapshot = snapshot }
        let lines = snapshot.lines
        guard let found = await Task.detached(operation: { Snapshot.search(lines, regex, timeout: 2) }).value else {
            throw ToolError("timeout", "정규식이 너무 복잡합니다. 더 단순하게 쓰세요.")
        }
        let body = found.isEmpty ? "(찾은 곳 없음)" : Snapshot.fit(Array(found.prefix(limit)), limit: Snapshot.defaultLimit)
        var notes = found.isEmpty ? [] : ["\(found.count)줄"]
        if found.count > limit { notes.append("앞의 \(limit)줄만") }
        if !settled { notes.append("loading: true") }
        return try call.page(tab, body, note: notes.isEmpty ? nil : notes.joined(separator: " · "))
    }
}
