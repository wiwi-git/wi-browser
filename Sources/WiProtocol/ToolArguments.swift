/// 도구에 넘긴 값. 이름은 `ToolCatalog`의 규격과 같다. 형식이 다른 값은 없는 것으로 본다.
public struct ToolArguments: Codable, Sendable {
    /// 폼에서 채울 칸 하나.
    public struct Field: Codable, Sendable, Equatable {
        public let ref: String
        /// AI가 빠뜨렸으면 nil.
        public let value: String?
        public init(ref: String, value: String?) {
            self.ref = ref
            self.value = value
        }
    }

    public enum Value: Codable, Sendable, Equatable {
        case bool(Bool), number(Double), string(String), fields([Field])

        public init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(Bool.self) {
                self = .bool(value)
            } else if let value = try? container.decode(Double.self) {
                self = .number(value)
            } else if let value = try? container.decode(String.self) {
                self = .string(value)
            } else {
                self = .fields(try container.decode([Field].self))
            }
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .bool(let value): try container.encode(value)
            case .number(let value): try container.encode(value)
            case .string(let value): try container.encode(value)
            case .fields(let value): try container.encode(value)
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
    public func fields(_ name: String) -> [Field] {
        if case .fields(let value) = values[name] { value } else { [] }
    }
    /// 생략하면 false.
    public func flag(_ name: String) -> Bool { values[name] == .bool(true) }
}
