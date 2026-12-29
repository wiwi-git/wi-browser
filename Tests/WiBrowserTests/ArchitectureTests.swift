import Foundation
import Testing

/// 한 모듈 안에서는 컴파일러가 막아 주지 않는 약속을 소스에서 확인한다. 근거: ADR 0004.
private let sources: [(path: String, text: String)] = {
    let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/WiBrowser").standardizedFileURL
    let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
    return files.filter { $0.pathExtension == "swift" }.compactMap { file in
        (try? String(contentsOf: file, encoding: .utf8)).map { (String(file.path.dropFirst(root.path.count + 1)), $0) }
    }
}()

@Test func 허가증은_권한_검사만_만든다() {
    #expect(!sources.isEmpty)
    let makers = sources.filter { $0.text.contains(#/:[^\n{]*\bInputPermit\b[^\n{]*\{/#) && !$0.text.contains("protocol InputPermit {") }
        .filter { $0.text.contains(#/(struct|class|enum|actor|extension)[^\n{]*:[^\n{]*\bInputPermit\b/#) }
    #expect(makers.map(\.path) == ["Agent/PolicyGate.swift"])
}
