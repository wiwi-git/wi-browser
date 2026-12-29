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

/// 사용자가 직접 누르는 것을 흉내 낸다.
private struct UserPermit: InputPermit { let webView: WKWebView }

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

        let ai = store.open(url, profile: .ai, owner: Session(id: 1), select: false)
        await eventually("AI 탭은 여전히 막는다") { ai.loadError != nil }
        #expect(ai.blockedCertificate == nil)
        store.openDespiteCertificate(ai)
        #expect(ai.loadError != nil)
    }
}

extension BrowserTests {
    /// 연결과 테스트 서버의 조작을 이미 허용한 AI.
    fileprivate func trusted(_ id: Int) -> Session {
        let session = Session(id: id)
        session.admitted = true
        session.grantedSites = ["127.0.0.1"]
        return session
    }
    fileprivate func call(_ router: ToolRouter, _ session: Session, _ tool: String, _ values: [String: any Sendable] = [:]) async -> ToolResponse {
        let args = ToolArguments(values.compactMapValues { value in
            switch value {
            case let value as String: .string(value)
            case let value as Bool: .bool(value)
            case let value as Int: .number(Double(value))
            case let value as Double: .number(value)
            default: nil
            }
        })
        return await router.handle(ToolRequest(id: 1, tool: tool, args: args), session: session)
    }
    fileprivate func ref(_ text: String, _ name: String) throws -> String {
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
        let router = ToolRouter(store: store), session = trusted(7)
        let page = await call(router, session, "navigate", ["url": server.url("/").absoluteString])
        let button = try ref(page.text, "파일 첨부"), wrong = try ref(page.text, "다른 버튼")

        func upload(_ ref: String, allow: Bool) async throws -> ToolResponse {
            async let result = call(router, session, "upload", ["ref": ref, "path": file])
            await eventually("승인을 묻는다") { !store.approvals.pending.isEmpty }
            let request = try #require(store.approvals.pending.first)
            #expect(request.title.contains("127.0.0.1") && request.detail.contains("wi-upload.txt"))
            store.approvals.answer(request.id, allow ? .allow : .deny)
            return await result
        }
        let denied = try await upload(button, allow: false)
        #expect(denied.isError && denied.text.contains("denied"))
        let misplaced = try await upload(wrong, allow: true)
        #expect(misplaced.text.contains("no_file_field"))
        // 앞의 승인이 남아 있으면 안 된다.
        let clicked = await call(router, session, "click", ["ref": button])
        #expect(clicked.text.contains("파일 선택창을 막았습니다"), "\(clicked.text)")
        let sent = try await upload(button, allow: true)
        #expect(sent.text.contains("받음 비밀아님"), "\(sent.text)")
        let folder = await call(router, session, "upload", ["ref": button, "path": "/tmp"])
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
        let answer = await store.approvals.ask("시험", detail: "", timeout: 0.1)
        #expect(answer == .none && store.approvals.pending.isEmpty)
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

// MARK: - 3단계: 권한과 승인

extension BrowserTests {
    /// 도구를 부르고, 승인을 물으면 답한다. 물은 제목을 함께 돌려준다.
    private func call(
        _ router: ToolRouter, _ session: Session, _ tool: String, answering answer: Approvals.Answer,
        before: () async throws -> Void = {}, _ values: [String: any Sendable]
    ) async throws -> (response: ToolResponse, title: String, detail: String) {
        async let response = call(router, session, tool, values)
        await eventually("승인을 묻는다") { !store.approvals.pending.isEmpty }
        let request = try #require(store.approvals.pending.first)
        try await before()
        store.approvals.answer(request.id, answer)
        return (await response, request.title, request.detail)
    }

    private func open(_ body: String, _ session: Session, extra: [String: (headers: String, body: String)] = [:]) async throws
        -> (router: ToolRouter, page: String, server: TestServer)
    {
        let server = try await TestServer(["/": (html, body)].merging(extra) { a, _ in a })
        browser.window.contentView?.layoutSubtreeIfNeeded()
        let router = ToolRouter(store: store)
        let page = await call(router, session, "navigate", ["url": server.url("/").absoluteString])
        try #require(!page.isError, "\(page.text)")
        return (router, page.text, server)
    }

    @Test func 위험한_버튼은_승인해야_눌린다() async throws {
        let session = trusted(1)
        let (router, page, _) = try await open("""
            <button onclick="o.textContent += '송금됨'">송금하기</button><button onclick="o.textContent += '열림'">자세히</button><p id=o>상태: </p>
            <button id=c onclick="o.textContent += '바뀐버튼'">게시</button>
            """, session)
        let send = try ref(page, "송금하기"), post = try ref(page, "게시")
        let denied = try await call(router, session, "click", answering: .deny, ["ref": send])
        #expect(denied.title.contains("결제") && denied.detail.contains("송금하기"))
        #expect(denied.response.text.contains("denied"))
        let silent = try await call(router, session, "click", answering: .none, ["ref": send])
        #expect(silent.response.text.contains("no_answer"))
        // 승인은 한 번에만 쓰인다.
        let allowed = try await call(router, session, "click", answering: .allow, ["ref": send])
        #expect(allowed.response.text.contains("상태: 송금됨"), "\(allowed.response.text)")
        let again = try await call(router, session, "click", answering: .deny, ["ref": send])
        #expect(again.response.isError)
        let safe = await call(router, session, "click", ["ref": try! ref(page, "자세히")])
        #expect(safe.text.contains("상태: 송금됨열림"), "\(safe.text)")
        // 기다리는 동안 버튼이 바뀌면 승인을 쓰지 않는다.
        let tab = session.currentTab!
        let swapped = try await call(router, session, "click", answering: .allow, before: {
            _ = try await tab.webView.evaluateJavaScript("document.getElementById('c').textContent = '모두 삭제'; 1")
        }, ["ref": post])
        #expect(swapped.response.text.contains("stale_ref"), "\(swapped.response.text)")
    }

    @Test func 폼과_키로_보내는_것도_묻는다() async throws {
        let session = trusted(1)
        let (router, page, _) = try await open("""
            <form method=post onsubmit="event.preventDefault(); o.textContent = '보냄'"><input type=hidden name=method value=get>
            <label>답장 <textarea name=body></textarea></label><button>확인</button></form>
            <form onsubmit="event.preventDefault(); o.textContent = '찾음'"><label>검색어 <input name=q></label></form>
            <div style="cursor:pointer" onclick="o.textContent='묶음'">편지 묶음<button style="display:block;margin:auto" onclick="event.stopPropagation();o.textContent='지움'">삭제</button></div>
            <p id=o></p>
            """, session)
        _ = await call(router, session, "type", ["ref": try! ref(page, "답장"), "text": "내일 봬요"])
        let form = try await call(router, session, "click", answering: .allow, ["ref": try! ref(page, "확인")])
        #expect(form.detail.contains("내일 봬요"), "보낼 내용을 보여준다: \(form.detail)")
        #expect(form.response.text.contains("보냄"), "\(form.response.text)")
        let enter = try await call(router, session, "press", answering: .deny, ["ref": try! ref(page, "답장"), "key": "Enter"])
        #expect(enter.response.text.contains("denied"))
        let search = await call(router, session, "type", ["ref": try! ref(page, "검색어"), "text": "키보드", "submit": true])
        #expect(search.text.contains("찾음"), "\(search.text)")
        // 묶음의 ref를 눌러도 실제로는 안쪽 버튼이 눌리는 자리면 그 버튼으로 판단한다.
        let tab = session.currentTab!
        let where_ = try await tab.webView.evaluateJavaScript("(r => [r.x + r.width / 2, r.y + r.height / 2])(document.querySelector('div button').getBoundingClientRect())") as? [Double]
        let spot = try #require(where_)
        let inner = try await call(router, session, "click_at", answering: .deny, ["x": spot[0], "y": spot[1]])
        #expect(inner.title.contains("삭제"), "\(inner.title)")
    }

    @Test func 처음_보는_AI와_사이트는_묻는다() async throws {
        let server = try await TestServer(["/": (html, "<button onclick=\"o.textContent = '눌림'\">자세히</button><p id=o></p>")])
        browser.window.contentView?.layoutSubtreeIfNeeded()
        let router = ToolRouter(store: store)
        let stranger = Session(id: 1)
        stranger.introduce("누구\nClaude")
        let refused = try await call(router, stranger, "navigate", answering: .deny, ["url": server.url("/").absoluteString])
        #expect(refused.response.text.contains("denied") && store.tabs.count == 1)
        let still = await call(router, stranger, "navigate", ["url": server.url("/").absoluteString])
        #expect(still.isError)

        let session = Session(id: 2)
        session.introduce("codex-cli")
        let page = try await call(router, session, "navigate", answering: .always, ["url": server.url("/").absoluteString]).response.text
        #expect(store.gate.permissions.clients == ["codex-cli"])
        let button = try ref(page, "자세히")
        let clicked = try await call(router, session, "click", answering: .always, ["ref": button])
        #expect(clicked.title.contains("127.0.0.1") && clicked.response.text.contains("눌림"), "\(clicked)")
        #expect(SitePermissions(paths: paths).level("127.0.0.1") == .act)

        // 거절한 사이트는 같은 연결에서 다시 묻지 않는다.
        store.setPermission("127.0.0.1", nil)
        let other = Session(id: 3)
        other.admitted = true
        _ = await call(router, other, "navigate", ["url": server.url("/").absoluteString])
        let no = try await call(router, other, "click", answering: .deny, ["ref": button])
        #expect(no.response.isError)
        let quiet = await call(router, other, "click", ["ref": button])
        #expect(quiet.text.contains("denied") && store.approvals.pending.isEmpty)
    }

    @Test func 차단한_사이트는_열지도_보여주지도_않는다() async throws {
        let session = trusted(1)
        let (router, page, server) = try await open("<title>비밀 제목</title><a id=a>이동</a><script>a.href = 'http://localhost:' + location.port + '/two'</script>", session, extra: ["/two": (html, "<p>차단된 내용</p>")])
        store.setPermission("localhost", .block)
        let direct = await call(router, session, "navigate", ["url": "http://localhost:\(server.url("/").port!)/two"])
        #expect(direct.text.contains("denied"))
        let link = await call(router, session, "click", ["ref": try! ref(page, "이동")])
        #expect(link.text.contains("차단한 사이트") && !link.text.contains("차단된 내용"), "\(link.text)")
        store.setPermission("127.0.0.1", .block)
        for tool in ["snapshot", "read_text", "screenshot"] {
            let out = await call(router, session, tool)
            #expect(out.text.contains("denied") && out.image == nil, "\(tool): \(out.text)")
        }
        let list = await call(router, session, "tabs", ["action": "list"])
        #expect(!list.text.contains("비밀 제목") && list.text.contains("차단한 사이트"), "\(list.text)")
        #expect(store.gate.permissions.level("sub.localhost") == .block)
    }

    @Test func 멈추면_대기_중인_동작도_취소한다() async throws {
        let session = trusted(1)
        let (router, page, _) = try await open("<button onclick=\"o.textContent = '지움'\">삭제</button><p id=o>그대로</p>", session)
        router.pauseWait = 1
        let target = try ref(page, "삭제")
        async let waiting = call(router, session, "click", ["ref": target])
        await eventually("승인을 묻는다") { !store.approvals.pending.isEmpty }
        store.pause(session, "일시정지")
        #expect(await waiting.text.contains("paused"))
        #expect(store.approvals.pending.isEmpty)
        let blocked = await call(router, session, "snapshot")
        #expect(blocked.text.contains("paused"))
        router.pauseWait = 10
        async let held = call(router, session, "snapshot")
        try await Task.sleep(for: .milliseconds(300))
        session.resume()
        #expect(await held.text.contains("resumed"))
        #expect(await call(router, session, "snapshot").text.contains("그대로"))
    }

    @Test func 사용자가_AI_탭을_만지면_멈춘다() async throws {
        let session = trusted(1)
        let (router, page, _) = try await open("<label>이름 <input></label><p>본문</p>", session)
        let tab = session.currentTab!
        browser.window.orderFront(nil)
        store.select(tab)
        browser.window.contentView?.layoutSubtreeIfNeeded()
        // AI가 보낸 키는 페이지가 쓰지 않아도 사용자의 입력으로 보지 않는다.
        _ = await call(router, session, "type", ["ref": try! ref(page, "이름"), "text": "가"])
        for key in ["Escape", "PageUp", "Tab"] { _ = await call(router, session, "press", ["key": key]) }
        #expect(!session.isPaused, "\(session.pauseReason ?? "")")

        func click(_ point: CGPoint) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                NSApp.sendEvent(NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: browser.window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
            }
        }
        let middle = tab.webView.convert(CGPoint(x: tab.webView.bounds.midX, y: tab.webView.bounds.midY), to: nil)
        // 사용자에게 넘긴 동안에는 만져도 멈추지 않는다.
        session.handover = Session.Handover(reason: "로그인")
        click(middle)
        #expect(!session.isPaused)
        session.handover = nil
        click(middle)
        #expect(session.isPaused)
        browser.window.orderOut(nil)
    }

    @Test func 승인_막대를_누른_것이_페이지로_새지_않는다() async throws {
        let session = trusted(1)
        let (router, page, _) = try await open("<button>송금하기</button>", session)
        let tab = session.currentTab!
        browser.window.orderFront(nil)
        store.select(tab)
        let target = try ref(page, "송금하기")
        async let waiting = call(router, session, "click", ["ref": target])
        await eventually("승인을 묻는다") { !store.approvals.pending.isEmpty }
        let area = tab.webView.convert(tab.webView.bounds, to: nil)
        // 막 나타났을 때와 버튼이 켜진 뒤 모두, 막대의 어느 곳도 웹페이지가 받지 않는다.
        for wait in [50, 700] {
            try await Task.sleep(for: .milliseconds(wait))
            browser.window.contentView?.layoutSubtreeIfNeeded()
            let leaks = stride(from: area.minX + 5, to: area.maxX, by: 20).filter { x in
                let hit = browser.window.contentView?.superview?.hitTest(CGPoint(x: x, y: area.maxY - 20))
                return hit?.isDescendant(of: tab.webView) == true
            }
            #expect(leaks.isEmpty, "\(wait)ms: \(leaks)")
        }
        // [거절]을 빠르게 두 번 누른다. 막대가 사라진 자리의 두 번째 클릭도 페이지로 가면 안 된다.
        let deny = CGPoint(x: area.maxX - 99, y: area.maxY - 21)
        for count in 1...2 {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                NSApp.sendEvent(NSEvent.mouseEvent(
                    with: type, location: deny, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: browser.window.windowNumber, context: nil, eventNumber: count, clickCount: count, pressure: 1)!)
            }
            try await Task.sleep(for: .milliseconds(120))
        }
        #expect(store.approvals.pending.isEmpty, "거절 버튼이 눌린다")
        #expect(!session.isPaused, "두 번째 클릭이 페이지로 갔다")
        #expect(await waiting.text.contains("denied"))
        browser.window.orderOut(nil)
    }

    @Test func 사용자에게_넘기고_기다린다() async throws {
        let session = trusted(1)
        let (router, _, _) = try await open("<p>로그인</p>", session)
        async let asked = call(router, session, "ask_user", ["reason": "로그인해 주세요"])
        await eventually("넘김") { session.handover != nil }
        let other = await call(router, session, "snapshot")
        #expect(other.text.contains("ask_user"))
        session.handover?.done = true
        #expect(await asked.text.contains("마쳤습니다"))
        async let again = call(router, session, "ask_user", ["reason": "한 번 더"])
        await eventually("넘김") { session.handover != nil }
        session.handover?.done = false
        #expect(await again.text.contains("denied"))
    }

    @Test func 다운로드와_확인창을_묻는다() async throws {
        let session = trusted(1)
        let (router, page, server) = try await open("""
            <a href="/f" download>받기</a><button onclick="o.textContent = confirm('정말요?') ? '지움' : '취소됨'">삭제</button><p id=o></p>
            """, session, extra: ["/f": ("Content-Type: application/octet-stream", "파일")])
        let start = await call(router, session, "click", ["ref": try! ref(page, "받기")])
        #expect(start.text.contains("승인을 기다리는"), "\(start.text)")
        await eventually("승인을 묻는다") { !store.approvals.pending.isEmpty }
        store.approvals.answer(store.approvals.pending[0].id, .allow)
        await eventually("받는다") { store.downloads.items.first.map { if case .done = $0.state { true } else { false } } == true }
        withExtendedLifetime(server) {}

        let target = try ref(page, "삭제")
        async let deleted = call(router, session, "click", ["ref": target])
        await eventually("승인을 묻는다") { !store.approvals.pending.isEmpty }
        store.approvals.answer(store.approvals.pending[0].id, .allow)
        await eventually("확인창도 묻는다") { store.approvals.pending.first?.detail == "정말요?" }
        store.approvals.answer(try #require(store.approvals.pending.first).id, .allow)
        #expect(await deleted.text.contains("지움"))
    }

    @Test func 기록에_입력한_글을_남기지_않는다() async throws {
        let session = trusted(1)
        let (router, page, _) = try await open("<label>이름 <input></label>", session)
        _ = await call(router, session, "type", ["ref": try! ref(page, "이름"), "text": "비밀이야기"])
        let entry = try #require(session.entries.last)
        #expect(entry.title == "입력" && entry.detail.contains("5자") && !entry.detail.contains("비밀이야기"), "\(entry.detail)")
    }
}

@Test func 위험한_동작을_가려낸다() {
    func button(_ name: String, hint: String = "") -> Risk? { Risk.of(Intent(tag: "button", role: "버튼", name: name, hint: hint)) }
    func link(_ name: String, _ href: String) -> Risk? { Risk.of(Intent(tag: "a", role: "링크", name: name, href: href)) }
    #expect(button("35,000원 결제하기") == .pay)
    #expect(button("Place order") == .pay)
    #expect(button("댓글 등록") == .send)
    #expect(button("Send") == .send)
    #expect(button("계정 탈퇴") == .delete)
    #expect(button("", hint: "btn delete row") == .delete)
    #expect(button("모두 동의") == .consent)
    for name in ["주문 내역", "댓글 보기", "다음", "검색", "로그인", "Sender info", "View order", "Reorder"] { #expect(button(name) == nil, "\(name)") }
    #expect(link("결제하기", "https://a.com/x") == .pay)
    #expect(link("계속", "https://a.com/account/delete?confirm=1") == .delete)
    #expect(link("정부, 재난지원금 송금 시작", "https://news.com/1") == nil)
    #expect(link("How to delete a branch", "https://a.com/docs/delete-branch") == nil)
    #expect(Risk.of(Intent(tag: "input", name: "메시지", editable: true), key: "Enter") == .send)
    #expect(Risk.of(Intent(tag: "textarea", editable: true, multiline: true, search: true), key: "Enter") == nil)
    #expect(Risk.of(Intent(tag: "body"), key: "cmd+Backspace") == .delete)
    #expect(Risk.of(Intent(tag: "input", name: "이름", editable: true), key: "Backspace") == nil)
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
