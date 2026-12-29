import WebKit
import WiProtocol

enum GoTool: Tool {
    static let name = "go"

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        let tab = try call.tab(), web = tab.webView
        let action = call.arguments.string("action")
        switch action {
        case "back": call.note("뒤로")
        case "forward": call.note("앞으로")
        case "reload": call.note("새로고침")
        default: throw ToolError("bad_arguments", "action은 back, forward, reload 중 하나입니다.")
        }
        let item = action == "back" ? web.backForwardList.backItem : action == "forward" ? web.backForwardList.forwardItem : nil
        guard let url = action == "reload" ? tab.shownURL : item?.url else {
            throw ToolError("no_history", "그쪽으로 갈 페이지가 없습니다. navigate를 쓰세요.")
        }
        try await call.gate.checkNavigate(call.session, url)
        try Task.checkCancellation()
        // 페이지가 주소만 바꾼 기록은 문서가 그대로라 오래 기다리지 않는다.
        try await call.load(in: tab, timeout: item == nil ? 10 : 3) {
            if let item { web.go(to: item) } else if tab.loadError != nil { web.load(URLRequest(url: url)) } else { web.reload() }
        }
        let (snapshot, settled) = try await PageReader.settle(tab.page, timeout: 10)
        return try call.report(tab, snapshot, settled: settled)
    }
}
