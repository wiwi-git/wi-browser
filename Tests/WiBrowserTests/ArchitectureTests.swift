import Foundation
import Testing

/// 한 모듈 안에서는 컴파일러가 막아 주지 않는 약속을 소스에서 확인한다. 근거: ADR 0004.
private let sources: [(path: String, text: String)] = {
    let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/WiBrowser").standardizedFileURL
    let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
    return files.filter { $0.pathExtension == "swift" }.compactMap { file in
        (try? String(contentsOf: file, encoding: .utf8)).map { (file.path.components(separatedBy: "/Sources/WiBrowser/").last!, $0) }
    }
}()

@Test func 허가증은_권한_검사만_만든다() {
    #expect(!sources.isEmpty)
    let makers = sources.filter { $0.text.contains(#/:[^\n{]*\bInputPermit\b[^\n{]*\{/#) && !$0.text.contains("protocol InputPermit {") }
        .filter { $0.text.contains(#/(struct|class|enum|actor|extension)[^\n{]*:[^\n{]*\bInputPermit\b/#) }
    #expect(makers.map(\.path) == ["Agent/PolicyGate.swift"])
}

/// 폴더마다 쓸 수 있는 다른 폴더. ADR 0004의 표와 같다.
private let allowed: [String: Set<String>] = [
    "App": ["UI", "Agent", "Browser", "Page", "Integrations"],
    "UI": ["Agent", "Browser", "Page", "Integrations"],
    "Agent": ["Browser", "Page"],
    "Browser": ["Page"],
    "Page": [],
    "Integrations": [],
]

@Test func 아래_계층은_위_계층을_모른다() {
    func layer(_ path: String) -> String { String(path.prefix { $0 != "/" }) }
    #expect(Set(sources.map { layer($0.path) }) == Set(allowed.keys))

    var owners: [String: String] = [:]
    for file in sources {
        for match in file.text.matches(of: #/(?m)^(?:@\w+ )*(?:final )?(?:class|struct|enum|protocol|actor) (\w+)/#) {
            owners[String(match.1)] = layer(file.path)
        }
    }
    #expect(owners["TabStore"] == "Browser" && owners["Session"] == "Agent" && owners["Page"] == "Page")

    for file in sources {
        let here = layer(file.path)
        // 주석과 글에 나온 이름은 세지 않는다.
        let code = file.text.replacing(#/(?m)//.*$/#, with: "").replacing(#/"[^"\n]*"/#, with: "\"\"")
        let used = Set(code.matches(of: #/\b[A-Z]\w+/#).map { String($0.0) })
        for name in used.sorted() {
            guard let owner = owners[name], owner != here else { continue }
            #expect(allowed[here]!.contains(owner), "\(file.path)이(가) \(owner)의 \(name)을(를) 씁니다")
        }
    }
}
