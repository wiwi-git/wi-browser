import Foundation
import Testing
import WiProtocol

@testable import WiBrowser

private func record(_ detail: String, tool: String = "클릭", host: String = "example.com", error: String? = nil, daysAgo: Double = 0) -> ActivityRecord {
    ActivityRecord(
        time: Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 - daysAgo * 86400).rounded()), ai: "Claude 1",
        session: "ABCD1234", tool: tool, detail: detail, error: error, host: host)
}

private func temporaryFolder() -> URL { URL(filePath: NSTemporaryDirectory() + "wi-log-" + UUID().uuidString + "/activity") }

private func mode(_ url: URL) throws -> Int? {
    try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
}

@Test func 작업_기록을_보관하고_찾는다() async throws {
    let folder = temporaryFolder(), log = ActivityLog(folder: folder.path)
    let saved = [record("\"보내기\"", error: "denied"), record("줄\n바꿈", tool: "이동", host: "news.example.org", daysAgo: 1)]
    saved.forEach(log.add)
    log.flush()

    // 앱을 다시 켜도 남아 있고, 하루에 한 파일이며, 본인만 읽을 수 있다.
    let found = await ActivityLog(folder: folder.path).records()
    #expect(found == saved)
    let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    #expect(files.count == 2)
    #expect(try mode(folder) == 0o700)
    for file in files { #expect(try mode(file) == 0o600) }

    #expect(found.filter { $0.matches("claude 보내기") } == [saved[0]])
    #expect(found.filter { $0.matches("NEWS.example") } == [saved[1]])
    #expect(found.filter { $0.matches("이동 denied") }.isEmpty)
    #expect(found.filter { $0.matches(" ") }.count == 2)
}

@Test func 끊긴_줄은_건너뛰고_이어_쓴다() async throws {
    let folder = temporaryFolder(), log = ActivityLog(folder: folder.path)
    log.add(record("하나"))
    log.flush()
    let file = try #require(try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
    let handle = try FileHandle(forWritingTo: file)
    try handle.seekToEnd()
    try handle.write(contentsOf: Data("{\"time\":1\n".utf8))
    try handle.close()
    log.add(record("둘"))
    #expect(Set(await log.records().map(\.detail)) == ["하나", "둘"])
}

@Test func 오래된_기록과_지운_기록은_남지_않는다() async throws {
    let folder = temporaryFolder(), log = ActivityLog(folder: folder.path)
    log.add(record("오래됨", daysAgo: 31))
    log.add(record("남음", daysAgo: 29))
    log.flush()
    let other = folder.appending(path: "메모.txt")
    try "내 파일".write(to: other, atomically: true, encoding: .utf8)

    let again = ActivityLog(folder: folder.path)
    #expect(await again.records().map(\.detail) == ["남음"])
    await again.clear()
    #expect(await again.records().isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["메모.txt"], "우리 파일만 지운다")
}

extension BrowserTests {
    @Test func 보관하는_기록에_입력한_글과_쿼리를_남기지_않는다() async throws {
        let server = try await TestServer(["/?token=secret": (html, "<label>이름 <input></label>")])
        browser.window.contentView?.layoutSubtreeIfNeeded()
        let router = ToolRouter(agents: agents), session = trusted(1)
        let page = await call(router, session, "navigate", ["url": server.url("/?token=secret").absoluteString])
        _ = await call(router, session, "type", ["ref": try! ref(page.text, "이름"), "text": "비밀이야기"])
        _ = await call(router, session, "click", ["ref": "e999"])

        let records = await agents.log.records().reversed()
        #expect(records.map(\.tool) == ["이동", "입력", "클릭"])
        #expect(records.map { $0.error == nil } == [true, true, false])
        #expect(records.allSatisfy { $0.host == "127.0.0.1" && $0.session == session.key && $0.ai == session.label })
        let folder = URL(filePath: paths.activity)
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(text.contains("5자") && !text.contains("비밀") && !text.contains("token") && !text.contains("secret"), "\(text)")
        }
    }
}
