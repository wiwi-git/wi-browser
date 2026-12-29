import Foundation

enum ScreenshotTool: Tool {
    static let name = "screenshot"

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        let tab = try call.tab()
        var area: CGRect?
        if let ref = try call.optionalRef() { area = try await PageReader.rect(ref, in: tab.page) }
        let shot = try await Screenshot.take(tab.page, of: area)
        try call.checkRead(tab)
        if area == nil { tab.page.shotSize = shot.size }
        let size = "\(Int(shot.size.width))x\(Int(shot.size.height))"
        let scope = area == nil ? "" : " (요소만 찍음. 좌표는 click_at에 쓸 수 없음)"
        return ToolOutput("탭 \(tab.id) · \(size)\(scope)", image: shot.data)
    }
}
