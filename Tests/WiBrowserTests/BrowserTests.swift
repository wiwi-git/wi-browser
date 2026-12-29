import AppKit
import Foundation
import Network
import Testing
import WebKit
import WiProtocol

@testable import WiBrowser

/// 정해 둔 응답만 주는 작은 HTTP 서버.
private final class TestServer: Sendable {
    let listener: NWListener
    init(_ pages: [String: (headers: String, body: String)]) async throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                let request = String(decoding: data ?? Data(), as: UTF8.self)
                let path = String(request.split(separator: " ").dropFirst().first ?? "/")
                var page = pages[path]
                // /private는 kim:pass 로그인이 필요하다.
                if path == "/private" {
                    page = request.contains("Basic a2ltOnBhc3M=") ? (html, "<title>로그인됨</title>") : nil
                }
                // 받은 쿠키를 돌려줘 프로필이 나뉘었는지 확인할 수 있게 한다.
                let cookie = request.split(separator: "\r\n").first { $0.lowercased().hasPrefix("cookie:") } ?? "cookie: 없음"
                let body = (page?.body ?? "없음").replacingOccurrences(of: "{{cookie}}", with: cookie)
                let head = "HTTP/1.1 \(page != nil ? 200 : path == "/private" ? 401 : 404) OK\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\(page == nil && path == "/private" ? "WWW-Authenticate: Basic realm=\"test\"\r\n" : "")\(page?.headers ?? "Content-Type: text/html; charset=utf-8")\r\n\r\n"
                connection.send(content: Data((head + body).utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listener.start(queue: .global())
        while listener.port == nil || listener.port == .any { try await Task.sleep(for: .milliseconds(10)) }
    }
    func url(_ path: String) -> URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)\(path)")! }
    deinit { listener.cancel() }
}

@MainActor
private func eventually(_ what: Comment, seconds: Double = 8, at location: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async {
    let end = Date.now.addingTimeInterval(seconds)
    while !condition(), Date.now < end { try? await Task.sleep(for: .milliseconds(50)) }
    #expect(condition(), what, sourceLocation: location)
}

private let html = "Content-Type: text/html; charset=utf-8"

@MainActor @Suite(.serialized)
struct BrowserTests {
    let paths: AppPaths
    let browser: BrowserWindow
    var store: TabStore { browser.store }

    init() {
        _ = NSApplication.shared
        paths = AppPaths(testDirectory: NSTemporaryDirectory() + "wi-" + UUID().uuidString)
        browser = BrowserWindow(store: TabStore(paths: paths))
        store.restore()
    }

    @Test func 탭을_닫으면_내_탭을_고르고_마지막이면_새로_연다() {
        let first = store.selected!
        let session = Session(id: 1)
        let ai = store.open(nil, profile: .ai, owner: session, select: false)
        session.currentTab = ai
        #expect(store.selected === first)
        browser.newTab()
        browser.closeTab()
        #expect(store.selected === first)
        browser.closeTab()
        #expect(store.selected !== ai && store.selected !== first)
        #expect(store.tabs.count == 2)
        store.close(ai)
        #expect(session.currentTab == nil)
    }

    @Test func 개인과_AI_프로필은_쿠키를_나눈다() async throws {
        let server = try await TestServer([
            "/set": (html + "\r\nSet-Cookie: login=personal; Path=/", "<title>설정</title>"),
            "/get": (html, "<title>{{cookie}}</title>"),
        ])
        let mine = store.selected!
        mine.webView.load(URLRequest(url: server.url("/set")))
        await eventually("쿠키 설정") { mine.title == "설정" }
        mine.webView.load(URLRequest(url: server.url("/get")))
        await eventually("개인 탭에는 쿠키가 있다") { mine.title.contains("login=personal") }
        let ai = store.open(server.url("/get"), profile: .ai, owner: Session(id: 1), select: false)
        await eventually("AI 탭에는 쿠키가 없다") { ai.title == "cookie: 없음" }
        // 개인 탭에는 읽기 스크립트가 없다.
        let script = try? await mine.webView.callAsyncJavaScript(
            "return typeof globalThis.__wi", in: nil, contentWorld: TabStore.world)
        #expect(script as? String == "undefined")
    }

    @Test func 파일을_받고_같은_이름은_덮어쓰지_않는다() async throws {
        let server = try await TestServer([
            "/f": ("Content-Type: text/plain\r\nContent-Disposition: attachment; filename=\"a.txt\"", "내용")
        ])
        for count in 1...2 {
            store.selected!.webView.load(URLRequest(url: server.url("/f")))
            await eventually("다운로드 \(count)") {
                store.downloads.items.count == count && store.downloads.items.allSatisfy { $0.state == .done }
            }
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: paths.downloads).sorted()
        #expect(names == ["a 2.txt", "a.txt"])
        let file = URL(filePath: paths.downloads + "/a.txt")
        #expect(try String(contentsOf: file, encoding: .utf8) == "내용")
        #expect(try file.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties != nil)
        #expect(store.selected!.loadError == nil)
    }

    @Test func 다시_켜면_내_탭과_방문_기록이_돌아온다() async throws {
        let server = try await TestServer(["/1": (html, "<title>하나</title>"), "/2": (html, "<title>둘</title>")])
        let tab = store.selected!
        tab.webView.load(URLRequest(url: server.url("/1")))
        await eventually("첫 페이지") { tab.title == "하나" && !tab.isLoading }
        tab.webView.load(URLRequest(url: server.url("/2")))
        await eventually("둘째 페이지") { tab.title == "둘" && !tab.isLoading }
        store.open(server.url("/1"), profile: .ai, owner: Session(id: 1), select: false)
        let other = store.open(server.url("/1"), select: true)
        await eventually("다른 탭") { other.title == "하나" }
        store.save()

        let again = TabStore(paths: paths)
        again.restore()
        #expect(again.tabs.map(\.title) == ["둘", "하나"])
        #expect(again.selected === again.tabs[1])
        let restored = again.tabs[0]
        #expect(restored.webView.url == nil, "고르기 전에는 불러오지 않는다")
        // 불러오지 않은 탭도 다시 저장된다.
        again.save()
        again.select(restored)
        await eventually("복원한 페이지") { restored.webView.title == "둘" }
        await eventually("뒤로 갈 수 있다") { restored.canGoBack }
        let mode = try FileManager.default.attributesOfItem(atPath: paths.tabs)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func 웹_프로세스가_죽으면_다시_연다() async throws {
        let server = try await TestServer(["/": (html, "<title>살아있음</title>")])
        let tab = store.selected!
        tab.webView.load(URLRequest(url: server.url("/")))
        await eventually("처음 열기") { tab.title == "살아있음" && !tab.isLoading }
        func pid() -> pid_t { tab.webView.value(forKey: "_webProcessIdentifier") as? pid_t ?? 0 }
        let first = pid()
        try #require(first > 0)
        kill(first, SIGKILL)
        await eventually("자동으로 다시 열림") { pid() > 0 && pid() != first && tab.webView.title == "살아있음" }
        #expect(tab.loadError == nil)
        try await Task.sleep(for: .milliseconds(300))
        kill(pid(), SIGKILL)
        await eventually("반복되면 멈추고 알림") { tab.loadError != nil }
    }

    @Test func 페이지에서_글을_찾는다() async throws {
        let server = try await TestServer(["/": (html, "<title>글</title>거북선은 군함이다")])
        browser.go(server.url("/").absoluteString)
        await eventually("열기") { store.selected!.title == "글" && !store.selected!.isLoading }
        browser.findText = "군함"
        await browser.find()
        #expect(!browser.findMissed)
        browser.findText = "비행기"
        await browser.find()
        #expect(browser.findMissed)
    }

    @Test func 열지_못한_주소를_알리고_다시_시도한다() async throws {
        let server = try await TestServer(["/": (html, "<title>열림</title>")])
        let tab = store.selected!
        browser.go("http://127.0.0.1:59999/")
        await eventually("오류 표시") { tab.loadError != nil }
        #expect(tab.shownURL?.port == 59999)
        browser.reload()
        #expect(tab.loadError == nil)
        await eventually("다시 시도하고 또 실패") { tab.loadError != nil }
        browser.go(server.url("/").absoluteString)
        await eventually("다른 주소는 열림") { tab.title == "열림" && tab.loadError == nil && tab.failedURL == nil }
    }
}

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
        let ai = store.open(server.url("/private"), profile: .ai, owner: Session(id: 1), select: false)
        await eventually("AI에게 알림") { ai.notices.contains { $0.contains("로그인창") } }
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
        try await InputDriver.click(at: CGPoint(x: 30, y: 30), in: tab.webView)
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

        let ai = store.open(url, profile: .ai, owner: Session(id: 1), select: false)
        await eventually("AI 탭은 여전히 막는다") { ai.loadError != nil }
        #expect(ai.blockedCertificate == nil)
        store.openDespiteCertificate(ai)
        #expect(ai.loadError != nil)
    }
}

extension BrowserTests {
    private func call(_ router: ToolRouter, _ session: Session, _ tool: String, _ fill: (inout ToolArguments) -> Void) async -> ToolResponse {
        var args = ToolArguments()
        fill(&args)
        return await router.handle(ToolRequest(id: 1, tool: tool, args: args), session: session)
    }
    private func ref(_ text: String, _ name: String) throws -> String {
        let line = try #require(text.split(separator: "\n").first { $0.contains("\"\(name)") && $0.contains("[") })
        return String(line[line.index(after: line.firstIndex(of: "[")!)..<line.firstIndex(of: "]")!])
    }

    @Test func 업로드는_승인해야만_된다() async throws {
        let server = try await TestServer([
            "/": (html, """
                <input type=file id=f hidden onchange="this.files[0].text().then(t => document.getElementById('o').textContent = '받음 ' + t)">
                <button onclick="f.click()">파일 첨부</button><button>다른 버튼</button><p id=o></p>
                """)
        ])
        let file = NSTemporaryDirectory() + "wi-upload.txt"
        try "비밀아님".write(toFile: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(atPath: file) }
        browser.window.contentView?.layoutSubtreeIfNeeded()
        let router = ToolRouter(store: store), session = Session(id: 7)
        let page = await call(router, session, "navigate") { $0.url = server.url("/").absoluteString }
        let button = try ref(page.text, "파일 첨부"), wrong = try ref(page.text, "다른 버튼")

        func upload(_ ref: String, allow: Bool) async throws -> ToolResponse {
            async let result = call(router, session, "upload") { $0.ref = ref; $0.path = file }
            await eventually("승인을 묻는다") { !store.approvals.pending.isEmpty }
            let request = try #require(store.approvals.pending.first)
            #expect(request.title.contains("127.0.0.1") && request.detail.contains("wi-upload.txt"))
            store.approvals.answer(request.id, allow)
            return await result
        }
        let denied = try await upload(button, allow: false)
        #expect(denied.isError && denied.text.contains("denied"))
        let misplaced = try await upload(wrong, allow: true)
        #expect(misplaced.text.contains("no_file_field"))
        // 앞의 승인이 남아 있으면 안 된다.
        let clicked = await call(router, session, "click") { $0.ref = button }
        #expect(clicked.text.contains("파일 선택창을 막았습니다"), "\(clicked.text)")
        let sent = try await upload(button, allow: true)
        #expect(sent.text.contains("받음 비밀아님"), "\(sent.text)")
        let folder = await call(router, session, "upload") { $0.ref = button; $0.path = "/tmp" }
        #expect(folder.isError && store.approvals.pending.isEmpty)
    }

    @Test func 본문에_스크립트와_숨은_글을_넣지_않는다() async throws {
        let filler = String(repeating: "보이는 본문입니다. ", count: 40)
        let server = try await TestServer([
            "/": (html, """
                <div role=main style="display:contents"><style>.secret{color:red}</style><script>var hiddenScript = 1</script><p>\(filler)</p></div>
                <article style="display:none"><p>숨은 글 \(filler)\(filler)</p></article>
                """)
        ])
        browser.window.contentView?.layoutSubtreeIfNeeded()
        let tab = store.open(server.url("/"), profile: .ai, owner: Session(id: 1), select: false)
        await eventually("열기") { tab.url?.path() == "/" && !tab.isLoading && !tab.frames.isEmpty }
        let text = try await PageReader.text(tab)
        #expect(text.contains("보이는 본문"))
        #expect(!text.contains("hiddenScript") && !text.contains(".secret") && !text.contains("숨은 글"), "\(text.prefix(300))")
    }

    @Test func 답이_없으면_거절한다() async {
        let allowed = await store.approvals.ask("시험", detail: "", timeout: 0.1)
        #expect(!allowed && store.approvals.pending.isEmpty)
    }

    @Test func 스크린샷에서_카드번호를_가린다() async throws {
        let server = try await TestServer([
            "/": (html, "<body style='margin:0;background:#0f0'><input autocomplete=cc-number value=4111 style='position:absolute;left:50px;top:40px;width:200px;height:50px;border:0;background:#fff'>")
        ])
        browser.window.contentView?.layoutSubtreeIfNeeded()
        let tab = store.open(server.url("/"), profile: .ai, owner: Session(id: 1), select: false)
        await eventually("열기") { tab.url?.path() == "/" && !tab.isLoading && !tab.frames.isEmpty }
        let shot = try await Screenshot.take(tab)
        let image = try #require(NSBitmapImageRep(data: shot.data))
        #expect(image.pixelsWide == Int(tab.webView.bounds.width))
        let hidden = try #require(image.colorAt(x: 150, y: 65)), outside = try #require(image.colorAt(x: 20, y: 65))
        #expect(hidden.brightnessComponent < 0.1)
        #expect(outside.greenComponent > 0.8)
    }
}

@Test @MainActor func 키_이름을_해석한다() throws {
    #expect(try InputDriver.parseKey("Shift+Tab").flags.contains(.shift))
    #expect(throws: ToolError.self) { try InputDriver.parseKey("a") }
    #expect(throws: ToolError.self) { try InputDriver.parseKey("Hyper+Enter") }
}

@MainActor @Test func 주소와_검색어를_구분한다() {
    #expect(AddressInput.url(from: " naver.com ")?.absoluteString == "https://naver.com")
    #expect(AddressInput.url(from: "localhost:3000/a")?.absoluteString == "http://localhost:3000/a")
    #expect(AddressInput.url(from: "http://a.kr")?.absoluteString == "http://a.kr")
    #expect(AddressInput.url(from: "맥북 가격")?.host() == "www.google.com")
    #expect(AddressInput.url(from: "swift")?.query() == "q=swift")
    #expect(AddressInput.url(from: "file:///etc/hosts") == nil)
    #expect(AddressInput.url(from: "") == nil)
}

@MainActor @Test func 받는_파일의_경로를_벗어나지_않는다() {
    let folder = URL(filePath: "/tmp/none", directoryHint: .isDirectory)
    #expect(Downloads.destination(for: "../../.ssh/key", in: folder).deletingLastPathComponent().path == "/tmp/none")
    #expect(Downloads.destination(for: "..", in: folder).lastPathComponent == "download")
}
