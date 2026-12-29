import Foundation
import WiProtocol

/// 본인만 읽을 수 있는 JSON 파일 하나.
struct PrivateFile<Value: Codable> {
    let path: String
    let paths: AppPaths

    /// 이해하지 못한 파일은 다음 저장에 덮어쓰이지 않게 옆으로 옮긴다.
    func read() -> Value? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        if let data = FileManager.default.contents(atPath: path), let value = try? JSONDecoder().decode(Value.self, from: data) {
            return value
        }
        try? FileManager.default.moveItem(atPath: path, toPath: "\(path).broken-\(UUID().uuidString.prefix(8))")
        return nil
    }

    @discardableResult
    func write(_ value: Value) -> Bool {
        guard let data = try? JSONEncoder().encode(value), (try? paths.prepare()) != nil,
            (try? data.write(to: URL(filePath: path), options: .atomic)) != nil
        else { return false }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        return true
    }
}
