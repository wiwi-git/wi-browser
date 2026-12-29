import Foundation

/// AI가 부를 수 있는 도구 하나. 규격은 `ToolCatalog`에 같은 이름으로 적는다.
@MainActor
protocol Tool {
    static var name: String { get }
    /// 사용자에게 넘긴 동안에도 쓸 수 있는지.
    static var worksDuringHandover: Bool { get }
    static func run(_ call: ToolCall) async throws -> ToolOutput
}

extension Tool {
    static var worksDuringHandover: Bool { false }
}

struct ToolOutput {
    var text: String
    /// JPEG.
    var image: Data?

    init(_ text: String, image: Data? = nil) {
        self.text = text
        self.image = image
    }
}

/// 새 도구는 여기에 한 줄 더한다. 규격과 짝이 맞는지는 테스트가 확인한다.
@MainActor
enum ToolRegistry {
    static let all: [any Tool.Type] = [
        NavigateTool.self, SnapshotTool.self, ReadTextTool.self, ScreenshotTool.self, ClickTool.self, ClickAtTool.self,
        TypeTool.self, SelectTool.self, PressTool.self, ScrollTool.self, WaitForTool.self, UploadTool.self, TabsTool.self,
        AskUserTool.self,
        GoTool.self,
        HoverTool.self,
        DragTool.self,
        FillFormTool.self,
        FindTool.self,
        DownloadsTool.self,
    ]
    static func tool(_ name: String) -> (any Tool.Type)? { all.first { $0.name == name } }
}
