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

public struct ToolArguments: Codable, Sendable {
    public var url: String?
    public var tab: Int?
    public var newTab: Bool?
    public var ref: String?
    public var full: Bool?
    public var double: Bool?
    public var text: String?
    public var append: Bool?
    public var submit: Bool?
    public var action: String?
    public var offset: Int?
    public var direction: String?
    public var amount: Double?
    public var refGone: String?
    public var timeout: Double?
    public var option: String?
    public var key: String?
    public var x: Double?
    public var y: Double?
    public var path: String?
    public var reason: String?

    public init() {}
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
