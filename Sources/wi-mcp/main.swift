import Foundation
import MCP
import WiProtocol

/// 앱과의 연결 하나. 이 연결이 앱에서는 AI 세션 하나가 된다.
actor AppLink {
    private var socket: LineSocket?
    private var nextID = 0
    private var client: String?

    func introduce(_ name: String) { client = name }

    func call(_ tool: String, _ args: ToolArguments) -> ToolResponse {
        nextID += 1
        do {
            let link = try socket ?? ControlSocket.connect()
            socket = link
            try link.send(ToolRequest(id: nextID, tool: tool, args: args, client: client))
            guard let line = link.readLine() else {
                throw ToolError("disconnected", "앱과 연결이 끊겼습니다. 다시 시도하세요. 이전 ref는 쓸 수 없습니다.")
            }
            return try JSONDecoder().decode(ToolResponse.self, from: line)
        } catch {
            socket = nil
            return ToolResponse(id: nextID, text: "\(error)", isError: true)
        }
    }
}

let link = AppLink()
let server = Server(
    info: .init(name: "wi-browser", version: "0.0.1"),
    admissionCheck: { context in if let name = context.clientInfo?.name { await link.introduce(name) } })

/// 도구의 규격을 MCP의 JSON 스키마로 바꾼다.
func schema(of spec: ToolSpec) -> Value {
    let properties = spec.parameters.map { parameter -> (String, Value) in
        var property: [String: Value] = ["type": .string(parameter.kind.rawValue)]
        if !parameter.description.isEmpty { property["description"] = .string(parameter.description) }
        if !parameter.choices.isEmpty { property["enum"] = .array(parameter.choices.map { .string($0) }) }
        return (parameter.name, .object(property))
    }
    return [
        "type": "object", "properties": .object(Dictionary(uniqueKeysWithValues: properties)),
        "required": .array(spec.parameters.filter(\.isRequired).map { .string($0.name) }),
    ]
}

/// 규격에 있는 값만, 규격의 형식일 때 앱에 넘긴다.
func arguments(for spec: ToolSpec, from input: [String: Value]) -> ToolArguments {
    let values = spec.parameters.compactMap { parameter -> (String, ToolArguments.Value)? in
        guard let value = input[parameter.name] else { return nil }
        let converted: ToolArguments.Value? = switch parameter.kind {
        case .string: value.stringValue.map { .string($0) }
        case .boolean: value.boolValue.map { .bool($0) }
        case .integer: value.intValue.map { .number(Double($0)) }
        case .number: (value.doubleValue ?? value.intValue.map(Double.init)).map { .number($0) }
        }
        return converted.map { (parameter.name, $0) }
    }
    return ToolArguments(Dictionary(uniqueKeysWithValues: values))
}

for spec in ToolCatalog.all {
    await server.addTool(Tool(name: spec.name, description: spec.description, inputSchema: schema(of: spec))) { input, _ in
        let response = await link.call(spec.name, arguments(for: spec, from: input))
        if let image = response.image.flatMap({ Data(base64Encoded: $0) }) {
            return .init(content: [.text(response.text), .image(image, mimeType: "image/jpeg")])
        }
        return response.isError ? .error(response.text) : .text(response.text)
    }
}

try await server.start(transport: StdioTransport())
try await server.waitUntilFinished()
