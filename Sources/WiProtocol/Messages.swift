import Foundation

/// 브리지가 앱으로 보내는 요청. 한 줄에 JSON 하나.
public struct ToolRequest: Codable, Sendable {
    public var id: Int
    public var tool: String
    public var args: ToolArguments
    /// MCP 클라이언트가 밝힌 이름. 화면 표시용이며 권한의 근거로 믿지 않는다.
    public var client: String?

    public init(id: Int, tool: String, args: ToolArguments, client: String? = nil) {
        self.client = client
        self.id = id
        self.tool = tool
        self.args = args
    }
}

public struct ToolResponse: Codable, Sendable {
    public var id: Int
    public var text: String
    public var isError: Bool
    /// base64로 담은 JPEG.
    public var image: String?

    public init(id: Int, text: String, isError: Bool, image: String? = nil) {
        self.image = image
        self.id = id
        self.text = text
        self.isError = isError
    }
}

/// AI가 다음 행동을 정할 수 있도록 코드와 설명을 함께 담는다.
public struct ToolError: Error, Sendable, CustomStringConvertible {
    public let code: String
    public let message: String

    public init(_ code: String, _ message: String) {
        self.code = code
        self.message = message
    }

    public var description: String { "\(code): \(message)" }
}
