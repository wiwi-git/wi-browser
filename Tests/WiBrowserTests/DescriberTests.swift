import AppKit
import Foundation
import Testing
import WebKit
import WiProtocol

@testable import WiBrowser

/// 정해 둔 답을 돌려주고, 받은 그림과 물음을 적어 둔다.
private final class FakeModel: PictureModel, @unchecked Sendable {
    var asked: [(picture: Data, question: String)] = []
    var problem: PictureModelProblem?
    var hangs = false
    func answer(picture: Data, instructions: String, question: String) -> AsyncThrowingStream<String, any Error> {
        asked.append((picture, question))
        return AsyncThrowingStream { stream in
            if hangs { return }
            stream.yield("로그인 ")
            stream.yield("화면입니다.")
            stream.finish(throwing: problem)
        }
    }
}

@MainActor private final class FakeVoice: Speech {
    var said: [String] = []
    var done: (@MainActor () -> Void)?
    func speak(_ text: String, language: String, speed: SpeechSpeed, done: @escaping @MainActor () -> Void) { said.append(text); self.done = done }
    func pause() {}
    func resume() {}
    func stop() { done = nil }
}

/// AI의 화면 설명.
extension BrowserTests {
    private func openPage(_ body: String, _ more: [String: (String, String)] = [:]) async throws -> Tab {
        let server = try await TestServer(["/a": (html, "<!doctype html><title>글</title><body style='margin:0;background:#fff'>\(body)")].merging(more) { a, _ in a })
        let tab = store.selected!
        tab.webView.load(URLRequest(url: server.url("/a")))
        await eventually("페이지") { tab.title == "글" && !tab.isLoading }
        return tab
    }

    @Test func 허락을_받은_뒤에만_화면을_보내고_더_물을_수_있다() async throws {
        let tab = try await openPage("<h1>로그인</h1>"), model = FakeModel(), voice = FakeVoice()
        let describer = ScreenDescriber(paths: store.paths)
        describer.model = model
        describer.speech = voice
        describer.describe(tab)
        #expect(describer.state == .asking && model.asked.isEmpty)
        describer.close()
        describer.describe(tab)
        #expect(describer.state == .asking, "취소하면 다음에도 묻는다")
        describer.agree()
        await eventually("설명") { describer.state == .done }
        #expect(describer.text == "로그인 화면입니다." && NSImage(data: model.asked[0].picture) != nil)

        describer.speak()
        #expect(describer.isSpeaking && voice.said == ["로그인 화면입니다."])
        describer.ask("버튼은 어디에 있어?")
        #expect(!describer.isSpeaking && voice.done == nil)
        await eventually("답") { describer.state == .done }
        #expect(model.asked.count == 2 && model.asked[1].question.contains("로그인 화면입니다.") && model.asked[1].question.hasSuffix("물음: 버튼은 어디에 있어?"))

        // 한 번 허락하면 다시 묻지 않는다.
        let next = ScreenDescriber(paths: store.paths)
        next.model = model
        next.describe(tab)
        #expect(next.state == .working)
        next.close()

        model.problem = .init("안 됩니다")
        describer.retry()
        await eventually("실패") { describer.state == .failed("안 됩니다") }
        model.hangs = true
        describer.retry()
        describer.close()
        #expect(describer.state == .hidden && describer.text.isEmpty)
        store.open(nil, select: true)
        describer.describe(store.selected!)
        #expect(describer.state == .failed("설명할 페이지가 없습니다."))
    }

    @Test func 비밀번호와_다른_사이트의_프레임은_가리고_보낸다() async throws {
        let fill = "border:0;padding:0;margin:0;display:block;width:200px;height:50px;background:#0f0"
        let other = try await TestServer(["/": (html, "<body style='background:#0f0'>")])
        let tab = try await openPage("""
            <input style='\(fill)'><input type=password style='\(fill)'><input name=passwd type=text style='\(fill)'>
            <iframe src=/in style='\(fill)'></iframe><iframe src='http://localhost:\(other.url("/").port!)/' style='\(fill)'></iframe>
            """, ["/in": (html, "<body style='margin:0;background:#0f0'><input autocomplete=cc-number style='\(fill);width:100px'>")])
        for _ in 0..<100 where try await SecretScript.rects(in: tab.webView).count != 4 { try await Task.sleep(for: .milliseconds(50)) }
        #expect(try await SecretScript.rects(in: tab.webView).count == 4)
        for zoom in [1.0, 1.5] {
            tab.webView.pageZoom = zoom
            let picture = try #require(NSBitmapImageRep(data: try await Screenshot.forUser(tab.webView, showsReader: false)))
            // 눌린 그림이라 조금씩 다르다. 초록이 보이는지만 본다.
            let seen = [(150, 25), (150, 75), (150, 125), (50, 175), (150, 175), (150, 225)].map { (picture.colorAt(x: $0.0, y: $0.1)?.greenComponent ?? -1) > 0.5 }
            #expect(seen == [true, false, false, false, true, false], "\(zoom)")
        }
    }

    /// 진짜 Claude 대신 셸 스크립트를 실행한다.
    @Test func Claude_Code의_답과_실패를_읽는다() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "wi-claude-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func run(_ script: String, limit: Duration = .seconds(20)) async throws -> String {
            let file = folder.appending(path: UUID().uuidString)
            try "#!/bin/sh\n\(script)\n".write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            var text = ""
            for try await piece in ClaudeCode(places: [file.path], limit: limit).answer(picture: Data(count: 400_000), instructions: "지시", question: "물음") { text += piece }
            return text
        }
        func piece(_ text: String) -> String { #"echo '{"type":"stream_event","event":{"delta":{"type":"text_delta","text":"\#(text)"}}}'"# }
        let end = #"echo '{"type":"result","is_error":false,"result":"x"}'"#
        // 그림을 끝까지 받고, 도구 없이 불렸는지도 본다.
        let checks = #"[ $(wc -c) -gt 500000 ] || exit 1; case "$*" in *"--tools  --strict-mcp-config --setting-sources  "*) ;; *) exit 1;; esac; [ -z "$ANTHROPIC_API_KEY" ] || exit 1"#
        #expect(try await run("\(checks)\n\(piece("가"))\necho 잡음\n\(piece("나"))\n\(end)") == "가나")
        await #expect(throws: PictureModelProblem("Claude Code에 로그인되어 있지 않습니다. 터미널에서 claude를 실행해 로그인하세요.")) {
            try await run(#"cat >/dev/null; echo '{"type":"result","is_error":true,"result":"Not logged in · Please run /login"}'"#)
        }
        // 그림을 받지 않고 죽어도 앱은 멀쩡하다.
        await #expect(throws: PictureModelProblem("Claude가 답을 끝내지 못했습니다. 다시 해 보세요.")) { try await run("exit 3") }
        await #expect(throws: PictureModelProblem("Claude가 제때 답하지 않았습니다. 다시 해 보세요.")) { try await run("exec sleep 30", limit: .milliseconds(300)) }
        await #expect(throws: PictureModelProblem.self) {
            for try await _ in ClaudeCode(places: []).answer(picture: Data(), instructions: "", question: "") {}
        }
    }
}
