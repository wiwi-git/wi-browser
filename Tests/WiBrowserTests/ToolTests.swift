import AppKit
import Foundation
import Testing
import WebKit
import WiProtocol

@testable import WiBrowser

/// AI 도구.
extension BrowserTests {
    /// 연결과 테스트 서버의 조작을 이미 허용한 AI.
    func trusted(_ id: Int) -> Session {
        let session = Session(id: id)
        session.admitted = true
        session.grantedSites = ["127.0.0.1"]
        return session
    }
    func call(_ router: ToolRouter, _ session: Session, _ tool: String, _ values: [String: any Sendable] = [:]) async -> ToolResponse {
        let args = ToolArguments(values.compactMapValues { value in
            switch value {
            case let value as String: .string(value)
            case let value as [ToolArguments.Field]: .fields(value)
            case let value as Bool: .bool(value)
            case let value as Int: .number(Double(value))
            case let value as Double: .number(value)
            default: nil
            }
        })
        return await router.handle(ToolRequest(id: 1, tool: tool, args: args), session: session)
    }
    func ref(_ text: String, _ name: String) throws -> String {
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
        let router = ToolRouter(agents: agents), session = trusted(7)
        let page = await call(router, session, "navigate", ["url": server.url("/").absoluteString])
        let button = try ref(page.text, "파일 첨부"), wrong = try ref(page.text, "다른 버튼")

        func upload(_ ref: String, allow: Bool) async throws -> ToolResponse {
            async let result = call(router, session, "upload", ["ref": ref, "path": file])
            await eventually("승인을 묻는다") { !agents.approvals.pending.isEmpty }
            let request = try #require(agents.approvals.pending.first)
            #expect(request.title.contains("127.0.0.1") && request.detail.contains("wi-upload.txt"))
            agents.approvals.answer(request.id, allow ? .allow : .deny)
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
        #expect(folder.isError && agents.approvals.pending.isEmpty)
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
        let tab = agents.open(server.url("/"), for: Session(id: 1))
        await eventually("열기") { tab.url?.path() == "/" && !tab.isLoading && !tab.page.frames.isEmpty }
        let text = try await PageReader.text(tab.page)
        #expect(text.contains("보이는 본문"))
        #expect(!text.contains("hiddenScript") && !text.contains(".secret") && !text.contains("숨은 글"), "\(text.prefix(300))")
    }

    @Test func 답이_없으면_거절한다() async {
        let answer = await agents.approvals.ask("시험", detail: "", timeout: 0.1)
        #expect(answer == .none && agents.approvals.pending.isEmpty)
    }

    @Test func 스크린샷에서_카드번호를_가린다() async throws {
        let server = try await TestServer([
            "/": (html, "<body style='margin:0;background:#0f0'><input autocomplete=cc-number value=4111 style='position:absolute;left:50px;top:40px;width:200px;height:50px;border:0;background:#fff'>")
        ])
        browser.window.contentView?.layoutSubtreeIfNeeded()
        let tab = agents.open(server.url("/"), for: Session(id: 1))
        await eventually("열기") { tab.url?.path() == "/" && !tab.isLoading && !tab.page.frames.isEmpty }
        let shot = try await Screenshot.take(tab.page)
        let image = try #require(NSBitmapImageRep(data: shot.data))
        #expect(image.pixelsWide == Int(tab.webView.bounds.width))
        let hidden = try #require(image.colorAt(x: 150, y: 65)), outside = try #require(image.colorAt(x: 20, y: 65))
        #expect(hidden.brightnessComponent < 0.1)
        #expect(outside.greenComponent > 0.8)
    }
}
