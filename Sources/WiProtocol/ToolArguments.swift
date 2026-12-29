/// 도구에 넘긴 값. 이름은 `ToolCatalog`의 규격과 같다. 형식이 다른 값은 없는 것으로 본다.
public struct ToolArguments: Codable, Sendable {
    public enum Value: Codable, Sendable, Equatable {
        case bool(Bool), number(Double), string(String)

        public init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(Bool.self) {
                self = .bool(value)
            } else if let value = try? container.decode(Double.self) {
                self = .number(value)
            } else {
                self = .string(try container.decode(String.self))
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .bool(let value): try container.encode(value)
            case .number(let value): try container.encode(value)
            case .string(let value): try container.encode(value)
            }
        }
    }

    private let values: [String: Value]

    public init(_ values: [String: Value] = [:]) { self.values = values }
    public init(from decoder: any Decoder) throws { values = try .init(from: decoder) }
    public func encode(to encoder: any Encoder) throws { try values.encode(to: encoder) }

    public func string(_ name: String) -> String? {
        if case .string(let value) = values[name] { value } else { nil }
    }
    public func number(_ name: String) -> Double? {
        if case .number(let value) = values[name] { value } else { nil }
    }
    public func integer(_ name: String) -> Int? { number(name).flatMap(Int.init(exactly:)) }
    /// 생략하면 false.
    public func flag(_ name: String) -> Bool { values[name] == .bool(true) }
}
