import Foundation
import WiProtocol

enum DownloadsTool: Tool {
    static let name = "downloads"

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        let session = call.session
        let end = ContinuousClock.now + .seconds(min(max(call.arguments.number("timeout") ?? 30, 0), 50))
        let tabs = { call.store.tabs.filter { $0.owner === session } }
        let waiting = { tabs().reduce(0) { $0 + ($1.ai?.waitingDownloads ?? 0) } }
        // 응답이 오기 전에는 파일인지 알 수 없으므로 함께 기다린다.
        while waiting() > 0 || tabs().contains(where: \.awaitsResponse) || session.downloads.contains(where: { $0.state == .running }) {
            guard ContinuousClock.now < end else { break }
            try await Task.sleep(for: .milliseconds(200))
        }
        var lines = session.downloads.map(line)
        lines += session.refusedDownloads.map { "사용자가 거절함 · \($0)" }
        if waiting() > 0 { lines.append("사용자의 승인이나 서버의 응답을 기다리는 파일 \(waiting())개") }
        if tabs().contains(where: \.awaitsResponse) { lines.append("아직 서버의 응답을 기다리는 탭이 있습니다. downloads를 다시 부르세요.") }
        // 파일 이름은 서버가 정하므로 신뢰하지 않는다.
        return ToolOutput(lines.isEmpty ? "받은 파일이 없습니다." : ToolCall.fenced(lines.joined(separator: "\n")))
    }

    private static func line(_ item: DownloadItem) -> String {
        switch item.state {
        case .running: return "받는 중 \(Int(item.progress * 100))% · \(item.name)"
        case .failed(let reason): return "실패 · \(item.name) · \(reason)"
        case .done:
            let size = (try? item.file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return "완료 · \(item.file.path) · \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))"
        }
    }
}
