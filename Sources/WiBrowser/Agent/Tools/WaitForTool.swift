import WiProtocol

enum WaitForTool: Tool {
    static let name = "wait_for"

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        let tab = try call.tab()
        let text = call.arguments.string("text").flatMap { $0.isEmpty ? nil : $0 }
        let gone = try call.optionalRef("ref_gone")
        guard text != nil || gone != nil else { throw ToolError("bad_arguments", "text나 ref_gone이 필요합니다.") }
        let seconds = min(max(call.arguments.number("timeout") ?? 10, 0.2), 30)
        let end = ContinuousClock.now + .seconds(seconds)
        while true {
            try call.checkRead(tab)
            if let error = tab.loadError { throw ToolError("load_failed", error) }
            if await isMet(text: text, gone: gone, in: tab) { return try await call.changes(in: tab, since: tab.page.lastSnapshot) }
            guard ContinuousClock.now < end else {
                throw ToolError("timeout", "\(seconds.formatted())초 동안 조건이 맞지 않았습니다. snapshot으로 상태를 확인하세요.")
            }
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    private static func isMet(text: String?, gone: ElementRef?, in tab: Tab) async -> Bool {
        if let gone, await PageReader.exists(gone, in: tab.page) { return false }
        guard let text else { return true }
        let lines = (try? await PageReader.snapshot(tab.page))?.lines ?? []
        return lines.contains { $0.text.localizedCaseInsensitiveContains(text) }
    }
}
