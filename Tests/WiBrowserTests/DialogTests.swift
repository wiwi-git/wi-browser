import AppKit
import Foundation
import Testing
import WebKit
import WiProtocol

@testable import WiBrowser

/// 웹페이지가 띄우는 창과 인증서.
extension BrowserTests {
    /// 떠 있는 시트를 찾아 칸을 채우고 버튼을 누른다.
    private func answer(_ button: String, fields: [String] = []) async throws {
        await eventually("시트가 뜬다: \(button)") { browser.window.attachedSheet != nil }
        let sheet = try #require(browser.window.attachedSheet)
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let views = all(sheet.contentView!)
        let inputs = views.compactMap { $0 as? NSTextField }.filter(\.isEditable)
        for (input, text) in zip(inputs, fields) { input.stringValue = text }
        try #require(views.compactMap { $0 as? NSButton }.first { $0.title == button }).performClick(nil)
        await eventually("시트가 닫힌다") { browser.window.attachedSheet !== sheet }
    }

    @Test func 알림창의_답을_페이지에_돌려준다() async throws {
        let server = try await TestServer([
            "/": (html, "<body><script>setTimeout(() => { alert('안녕'); const a = confirm('할까요'), b = confirm('또'), c = prompt('이름', '기본'); document.title = [a, b, c].join() }, 50)</script>")
        ])
        browser.go(server.url("/").absoluteString)
        try await answer("확인")
        try await answer("확인")
        try await answer("취소")
        try await answer("확인", fields: ["홍길동"])
        await eventually("답이 전달된다") { store.selected!.title == "true,false,홍길동" }
    }

    @Test func 서버_로그인창으로_로그인한다() async throws {
        let server = try await TestServer([:])
        browser.go(server.url("/private").absoluteString)
        try await answer("로그인", fields: ["kim", "wrong"])
        try await answer("로그인", fields: ["kim", "pass"])
        await eventually("로그인됨") { store.selected!.title == "로그인됨" }
        // AI 탭에서는 창을 띄우지 않고 알린다.
        let ai = agents.open(server.url("/private"), for: Session(id: 1))
        await eventually("AI에게 알림") { ai.ai!.notices.contains { $0.contains("로그인창") } }
        #expect(browser.window.attachedSheet == nil)
    }

    @Test func 고른_파일을_페이지에_넘긴다() async throws {
        let server = try await TestServer([
            "/": (html, "<body style='margin:0'><input type=file style='width:300px;height:60px' onchange='this.files[0].text().then(t => document.title = this.files[0].name + t)'>")
        ])
        let file = URL(filePath: NSTemporaryDirectory() + "wi-첨부.txt")
        try "내용".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        store.pickFiles = { _, _ in [file] }
        browser.window.contentView?.layoutSubtreeIfNeeded()
        let tab = store.selected!
        browser.go(server.url("/").absoluteString)
        await eventually("열기") { tab.url?.path() == "/" && !tab.isLoading }
        try await InputDriver.click(at: CGPoint(x: 30, y: 30), with: UserPermit(webView: tab.webView))
        await eventually("파일이 전달된다") { tab.title.precomposedStringWithCanonicalMapping == "wi-첨부.txt내용" }
    }

    @Test func 믿을_수_없는_인증서는_막고_사용자만_허용한다() async throws {
        let folder = NSTemporaryDirectory() + "wi-tls-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try "<meta charset=utf-8><title>자체 서명</title>".write(toFile: folder + "/index.html", atomically: true, encoding: .utf8)
        let port = Int.random(in: 20000...40000)
        let server = Process()
        server.executableURL = URL(filePath: "/bin/sh")
        server.arguments = ["-c", """
            cd "$0" && openssl req -x509 -newkey rsa:2048 -nodes -keyout key.pem -out cert.pem -days 2 -subj /CN=localhost 2>/dev/null
            exec python3 -c 'import http.server as h, ssl, sys
            c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.load_cert_chain("cert.pem", "key.pem")
            s = h.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), h.SimpleHTTPRequestHandler)
            s.socket = c.wrap_socket(s.socket, server_side=True); open("ready", "w").close(); s.serve_forever()' "$1"
            """, folder, "\(port)"]
        server.standardError = FileHandle.nullDevice
        try server.run()
        defer { server.terminate(); try? FileManager.default.removeItem(atPath: folder) }
        await eventually("서버 준비") { FileManager.default.fileExists(atPath: folder + "/ready") }

        let url = URL(string: "https://127.0.0.1:\(port)/")!
        let tab = store.selected!
        browser.go(url.absoluteString)
        await eventually("막는다") { tab.loadError != nil }
        #expect(tab.blockedCertificate?.host == "127.0.0.1")
        #expect(tab.title != "자체 서명")
        store.openDespiteCertificate(tab)
        await eventually("허용하면 열린다") { tab.title == "자체 서명" }

        let ai = agents.open(url, for: Session(id: 1))
        await eventually("AI 탭은 여전히 막는다") { ai.loadError != nil }
        #expect(ai.blockedCertificate == nil)
        store.openDespiteCertificate(ai)
        #expect(ai.loadError != nil)
    }
}
