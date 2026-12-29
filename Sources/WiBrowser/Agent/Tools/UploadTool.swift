import WiProtocol

enum UploadTool: Tool {
    static let name = "upload"

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        let tab = try call.tab(), ref = try call.ref()
        let file = try PolicyGate.checkedFile(call.arguments.string("path"))
        let host = try await PageReader.host(of: ref, in: tab.page)
        // 누를 수 없는 요소면 사용자에게 묻기 전에 알린다.
        _ = try await PageReader.locate(ref, in: tab.page)
        call.note(file.url.lastPathComponent)
        let permit = try await call.gate.authorizeUpload(call.session, tab, host: host, file: file)
        let (point, spot) = try await PageReader.locate(ref, in: tab.page)
        tab.ai?.approvedUpload = (file.url, host)
        defer { tab.ai?.approvedUpload = nil }
        return try await call.act(on: tab) {
            try await call.press(at: point, box: spot.box?.rect, with: permit)
            for _ in 0..<40 where tab.ai?.approvedUpload != nil { try await Task.sleep(for: .milliseconds(50)) }
            if tab.ai?.approvedUpload != nil {
                throw ToolError("no_file_field", "눌러도 파일을 요청하지 않는 요소입니다. 파일 칸이나 첨부 버튼의 ref를 쓰세요.")
            }
        }
    }
}
