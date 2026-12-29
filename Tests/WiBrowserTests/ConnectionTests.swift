import Foundation
import Testing
import WiProtocol

@testable import WiBrowser

private let entry = "{ \"command\": \"/앱/wi-mcp\", \"args\": [] }"
private func json(_ text: String, _ value: String?) throws -> String {
    try ConfigText.json(text, servers: "mcpServers", name: "wi-browser", value: value)
}

@Test(arguments: [
    "{}", "{\n}\n", "{\"a\":1}", "{\n  \"b\": [1, {\"mcpServers\": \"}\"}],\n  \"n\": 1.10\n}\n",
    "{\n\t\"mcpServers\": {\n\t\t\"다른\\\"것\": {\"command\": \"x\\\\\"}\n\t},\n\t\"u\": \"a\\/b\"\n}",
])
func JSON_설정은_우리_항목만_바뀐다(_ text: String) throws {
    let added = try json(text, entry)
    #expect(ConfigText.jsonCommand(added, servers: "mcpServers", name: "wi-browser") == "/앱/wi-mcp")
    // 다시 연결해도 하나만 있고, 빼면 처음과 같다.
    let again = try json(added, entry.replacingOccurrences(of: "/앱", with: "/새"))
    #expect(again.components(separatedBy: "\"wi-browser\"").count == 2)
    #expect(ConfigText.jsonCommand(again, servers: "mcpServers", name: "wi-browser") == "/새/wi-mcp")
    let removed = try json(again, nil)
    if text.contains("1") || text.contains("mcpServers") { #expect(removed == text) } else { #expect(removed.filter { !$0.isWhitespace } == "{}") }
    #expect(try json(text, nil) == text)
}

@Test func JSON_항목의_자리가_달라도_뺀다() throws {
    let middle = "{\"mcpServers\": {\"a\": 1, \"wi-browser\": {\"command\": \"x\"}, \"b\": 2}, \"z\": 0}"
    #expect(try json(middle, nil) == "{\"mcpServers\": {\"a\": 1, \"b\": 2}, \"z\": 0}")
    let last = "{\"z\": 0, \"mcpServers\": {\"a\": 1, \"wi-browser\": {\"command\": \"x\"}}}"
    #expect(try json(last, nil) == "{\"z\": 0, \"mcpServers\": {\"a\": 1}}")
}

@Test(arguments: ["{", "[]", "{\"a\": 1,}x", "// 주석\n{}", "{\"mcpServers\": []}"])
func 이해하지_못한_JSON은_바꾸지_않는다(_ text: String) {
    #expect(throws: ToolError.self) { try json(text, entry) }
}

@Test func TOML_설정은_우리_표만_바뀐다() throws {
    let text = "model = \"x\"\n\n[mcp_servers.node]\ncommand = \"node\"\nargs = [\n  \"a\",\n]\n\n[projects.\"/a.b\"]\ntrust = \"y\"\n"
    let added = try ConfigText.toml(text, name: "wi-browser", command: "/앱 \"1\"/wi-mcp")
    #expect(added.hasPrefix(text))
    #expect(ConfigText.tomlCommand(added, name: "wi-browser") == "/앱 \"1\"/wi-mcp")
    #expect(ConfigText.tomlCommand(added, name: "node") == "node")
    let moved = try ConfigText.toml(added + "startup_timeout_sec = 20\n\n[mcp_servers.wi-browser.tools.click]\napproval_mode = \"approve\"\n\n[tui]\nx = 1\n", name: "wi-browser", command: "/b")
    #expect(ConfigText.tomlCommand(moved, name: "wi-browser") == "/b" && moved.contains("approval_mode") && moved.contains("startup_timeout_sec"))
    #expect(try ConfigText.toml(added, name: "wi-browser", command: nil) == text)
    #expect(try ConfigText.toml(moved, name: "wi-browser", command: nil) == text + "\n[tui]\nx = 1\n")
    for odd in ["mcp_servers = { a = {} }\n", "mcp_servers.a.command = \"x\"\n", "a = \"\"\"\n[mcp_servers.wi-browser]\n\"\"\"\n"] {
        #expect(throws: ToolError.self) { try ConfigText.toml(odd, name: "wi-browser", command: "/b") }
    }
}

@MainActor @Test func 버튼은_백업하고_등록하고_되돌린다() throws {
    let paths = AppPaths(testDirectory: NSTemporaryDirectory() + "wi-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(atPath: paths.support) }
    #expect(paths.home.hasPrefix(NSTemporaryDirectory()))
    let home = URL(filePath: paths.home)
    let real = home.appending(path: "dotfiles"), codex = home.appending(path: ".codex")
    for folder in [real, codex] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    // 링크로 관리하는 설정은 링크를 남기고 실제 파일을 바꾼다.
    let file = real.appending(path: "claude.json"), original = "{\n  \"token\": \"비밀\"\n}\n"
    try original.write(to: file, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    try FileManager.default.createSymbolicLink(at: home.appending(path: ".claude.json"), withDestinationURL: file)

    let connections = Connections(paths: paths, bridge: "/bin/ls")
    #expect(connections.status == [.desktop: .missing, .code: .off, .codex: .off])
    connections.connect(.code)
    connections.connect(.codex)
    #expect(connections.status == [.desktop: .missing, .code: .on, .codex: .on], "\(connections.messages)")
    func mode(_ url: URL) throws -> Int? { try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int }
    #expect(try mode(file) == 0o600)
    #expect(try mode(codex.appending(path: "config.toml")) == 0o600)
    let backups = try FileManager.default.contentsOfDirectory(at: real, includingPropertiesForKeys: nil).filter { $0.lastPathComponent.contains("wi-backup") }
    #expect(backups.count == 1)
    #expect(try String(contentsOf: backups[0], encoding: .utf8) == original)
    #expect(try mode(backups[0]) == 0o600)
    #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: home.appending(path: ".claude.json").path)) != nil)

    #expect(Connections(paths: paths, bridge: "/bin/cat").status[.code] == .moved("/bin/ls"))
    connections.disconnect(.code)
    #expect(try String(contentsOf: file, encoding: .utf8) == original)
    // 임시 경로에서 실행 중이면 등록하지 않는다.
    let translocated = Connections(paths: paths, bridge: "/private/var/AppTranslocation/x/wi-mcp")
    translocated.connect(.code)
    #expect(translocated.status[.code] == .off)
    #expect(try String(contentsOf: file, encoding: .utf8) == original)
}
