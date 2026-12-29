import Foundation

enum NavigateTool: Tool {
    static let name = "navigate"

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        let url = try PolicyGate.checkedURL(call.arguments.string("url"))
        call.note((url.host() ?? "") + url.path())
        try await call.store.gate.checkNavigate(call.session, url)
        let tab = try await open(url, call)
        call.session.currentTab = tab
        let (snapshot, settled) = try await PageReader.settle(tab, timeout: 10)
        return try call.report(tab, snapshot, settled: settled)
    }

    private static func open(_ url: URL, _ call: ToolCall) async throws -> Tab {
        let hasTab = call.arguments.integer("tab") != nil || call.session.currentTab != nil
        guard hasTab, !call.arguments.flag("new_tab") else {
            return call.store.open(url, profile: .ai, owner: call.session, select: call.store.followsAI)
        }
        let tab = try call.tab()
        tab.clearError()
        tab.webView.load(URLRequest(url: url))
        // 이전 페이지를 새 페이지로 착각하지 않도록 문서가 바뀔 때까지 기다린다.
        let old = Set(tab.frames.keys)
        for _ in 0..<100 where tab.loadError == nil && !old.isDisjoint(with: tab.frames.keys) {
            try await Task.sleep(for: .milliseconds(100))
        }
        return tab
    }
}
