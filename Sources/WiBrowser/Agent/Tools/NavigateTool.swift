import Foundation
import WiProtocol

enum NavigateTool: Tool {
    static let name = "navigate"

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        let url = try PolicyGate.checkedURL(call.arguments.string("url"))
        call.note((url.host() ?? "") + url.path())
        try await call.gate.checkNavigate(call.session, url)
        let tab = try await open(url, call)
        call.session.currentTab = tab
        let (snapshot, settled) = try await PageReader.settle(tab.page, timeout: 10)
        return try call.report(tab, snapshot, settled: settled)
    }

    private static func open(_ url: URL, _ call: ToolCall) async throws -> Tab {
        let hasTab = call.arguments.integer("tab") != nil || call.session.currentTab != nil
        guard hasTab, !call.arguments.flag("new_tab") else {
            return call.agents.open(url, for: call.session)
        }
        let tab = try call.tab()
        if tab.ai?.staysOnSite(url) == false {
            throw ToolError("other_site", "탭 \(tab.id)은 사용자가 넘겨준 탭이라 \(tab.ai?.loan?.site ?? "") 안에서만 이동할 수 있습니다. 다른 사이트는 new_tab으로 여세요.")
        }
        try await call.load(in: tab, timeout: 10) { tab.webView.load(URLRequest(url: url)) }
        return tab
    }
}
