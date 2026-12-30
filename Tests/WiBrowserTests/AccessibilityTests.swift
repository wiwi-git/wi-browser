import AppKit
import Foundation
import Testing
import WebKit
import WiProtocol

@testable import WiBrowser

/// 소리를 내지 않고, 읽으라고 받은 것만 적어 둔다.
@MainActor
private final class SilentSpeech: Speech {
    var spoken: [(text: String, language: String, speed: SpeechSpeed)] = []
    var isPaused = false
    private var done: (@MainActor () -> Void)?
    func speak(_ text: String, language: String, speed: SpeechSpeed, done: @escaping @MainActor () -> Void) {
        spoken.append((text, language, speed))
        self.done = done
        isPaused = false
    }
    func pause() { isPaused = true }
    func resume() { isPaused = false }
    func stop() { done = nil }
    func finish() { done?() }
}

/// 소리로 읽기와 VoiceOver 알림.
extension BrowserTests {
    private static let page = """
        <!doctype html><html lang=ko><title>글</title><header>머리말</header><nav>메뉴 하나</nav>
        <main><h1>제목입니다</h1><p>첫 문장입니다. <b>둘째</b> 문장은 <a href=#>링크</a>가 있습니다.</p>
        <p hidden>숨은 글</p><p style="display:none">안 보이는 글</p><button>버튼</button><aside>광고</aside>
        <p>The third block is written in English. It has two sentences.</p><p>***</p>
        <p>\(String(repeating: "본문을 본문답게 길게 만드는 문장입니다. ", count: 12))</p></main><footer>바닥글</footer>
        """

    @Test func 본문만_문장으로_나눠_차례로_읽는다() async throws {
        let server = try await TestServer(["/a": (html, Self.page), "/b": (html, "<title>나</title><p>다른 문서")])
        let tab = store.selected!, reader = store.readAloud, speech = SilentSpeech()
        reader.speech = speech
        await reader.start(tab)
        #expect(reader.state == .idle && reader.problem != nil)
        tab.webView.load(URLRequest(url: server.url("/a")))
        await eventually("페이지") { tab.title == "글" && !tab.isLoading }
        await reader.start(tab)
        #expect(reader.problem == nil)
        #expect(reader.sentences.prefix(5).map(\.text) == [
            "제목입니다", "첫 문장입니다.", "둘째 문장은 링크가 있습니다.", "The third block is written in English.", "It has two sentences.",
        ])
        #expect(!reader.sentences.contains { $0.text.contains(/숨은|안 보이는|버튼|광고|메뉴|머리말|바닥글|\*/) })
        await eventually("첫 문장") { speech.spoken.count == 1 }
        speech.finish()
        await eventually("다음 문장") { speech.spoken.count == 2 }
        reader.move(2)
        await eventually("건너뜀") { speech.spoken.count == 3 }
        #expect(speech.spoken.map(\.language) == ["ko", "ko", "en"] && speech.spoken[2].text.hasPrefix("The third"))
        // 멈췄다가 이어 읽는다. 멈춘 동안 빠르기를 바꾸면 그 문장을 새 빠르기로 다시 읽는다.
        reader.toggle()
        #expect(speech.isPaused && reader.state == .paused)
        reader.toggle()
        #expect(!speech.isPaused && speech.spoken.count == 3)
        reader.toggle()
        reader.setSpeed(.faster)
        reader.toggle()
        await eventually("새 빠르기") { speech.spoken.last?.speed == .faster }
        #expect(ReadAloud(paths: paths).speed == .faster)
        // 다른 문서로 가면 멈춘다.
        tab.webView.load(URLRequest(url: server.url("/b")))
        await eventually("멈춤") { reader.state == .idle }
        #expect(reader.sentences.isEmpty)
    }

    @Test func 목소리는_끝까지_읽었을_때만_알린다() async throws {
        let speech = SystemSpeech()
        speech.volume = 0
        var ended: [String] = []
        speech.speak("오래 걸리는 긴 문장을 읽다가 도중에 다른 문장으로 넘어갑니다.", language: "ko", speed: .normal) { ended.append("긴 문장") }
        try await Task.sleep(for: .seconds(0.3))
        speech.speak("네", language: "ko", speed: .fastest) { ended.append("네") }
        await eventually("끝") { !ended.isEmpty }
        speech.speak("Hello there", language: "en", speed: .normal) { ended.append("멈춤") }
        speech.stop()
        try await Task.sleep(for: .seconds(0.5))
        #expect(ended == ["네"])
    }

    @Test func 읽는_문장만_칠하고_페이지는_바꾸지_않는다() async throws {
        let server = try await TestServer(["/a": (html, Self.page)])
        let tab = store.selected!, web = tab.webView
        web.load(URLRequest(url: server.url("/a")))
        await eventually("페이지") { tab.title == "글" && !tab.isLoading }
        func js(_ code: String) async throws -> String? { try await web.callAsyncJavaScript(code, contentWorld: .page) as? String }
        let before = try await js("return document.documentElement.outerHTML")
        let article = try await ArticleScript.article(in: web), sentence = ReadAloud.sentences(article.blocks, page: "ko")[2]
        #expect(await ArticleScript.mark(sentence.range, block: sentence.block, token: article.token, in: web))
        #expect(try await js("return [...CSS.highlights.get('wi-reading')].map(String).join('').trim()") == "둘째 문장은 링크가 있습니다.")
        #expect(try await js("return document.documentElement.outerHTML") == before)
        #expect(try await js("return typeof globalThis.__read") == "undefined")
        // 문단이 없어졌거나 다른 문서면 거짓이다.
        #expect(!(await ArticleScript.mark(sentence.range, block: sentence.block, token: "다른 문서", in: web)))
        _ = try await js("document.querySelector('main').remove(); return ''")
        #expect(!(await ArticleScript.mark(sentence.range, block: sentence.block, token: article.token, in: web)))
        ArticleScript.clear(in: web)
        #expect(try await js("return String(document.adoptedStyleSheets.length)") == "0")
    }

    @Test func 화면에_뜬_것을_VoiceOver로도_알린다() async throws {
        browser.window.orderFront(nil)
        defer { browser.window.orderOut(nil) }
        browser.newTab()
        await eventually("새 탭") { Announcer.last == "새 탭을 열었습니다" }
        let answer = Task { await agents.approvals.ask("보내기를 누를까요?", detail: "example.com") }
        await eventually("승인 요청") { Announcer.last == "보내기를 누를까요?. example.com" }
        answer.cancel()
        if let id = agents.approvals.pending.first?.id { agents.approvals.answer(id, .deny) }
        _ = await answer.value
        #expect("새로고침 (⌘R)".withoutKeys == "새로고침" && "AI 활동".withoutKeys == "AI 활동")
    }

    @Test func 줄바꿈으로_나눈_글을_붙여_읽지_않는다() async throws {
        let server = try await TestServer(["/a": (html, "<!doctype html><title>글</title><article>첫째 줄이다<br>둘째 줄이다.<br><br>셋째 문단은 소스에서만\n줄을 바꿨다. <b>끝</b>이다.</article>")])
        let tab = store.selected!
        tab.webView.load(URLRequest(url: server.url("/a")))
        await eventually("페이지") { tab.title == "글" && !tab.isLoading }
        let article = try await ArticleScript.article(in: tab.webView), sentences = ReadAloud.sentences(article.blocks, page: "ko")
        #expect(sentences.map(\.text).joined(separator: "|").replacing("|둘째", with: " 둘째") == "첫째 줄이다 둘째 줄이다.|셋째 문단은 소스에서만 줄을 바꿨다.|끝이다.")
        let last = sentences.last!
        #expect(await ArticleScript.mark(last.range, block: last.block, token: article.token, in: tab.webView))
        #expect(try await tab.webView.callAsyncJavaScript("return [...CSS.highlights.get('wi-reading')].map(String).join('').trim()", contentWorld: .page) as? String == "끝이다.")
    }

    @Test func 읽을_준비를_하는_사이에_탭을_닫거나_못_읽으면_흔적을_남기지_않는다() async throws {
        let server = try await TestServer(["/a": (html, Self.page), "/empty": (html, "<!doctype html><title>빈</title><p>***</p>")])
        let tab = store.selected!, reader = store.readAloud, speech = SilentSpeech()
        reader.speech = speech
        func left() async throws -> String? { try await tab.webView.callAsyncJavaScript("return typeof globalThis.__read", contentWorld: ArticleScript.world) as? String }
        tab.webView.load(URLRequest(url: server.url("/empty")))
        await eventually("빈 페이지") { tab.title == "빈" && !tab.isLoading }
        await reader.start(tab)
        #expect(reader.problem != nil && reader.state == .idle)
        #expect(try await left() == "undefined")
        tab.webView.load(URLRequest(url: server.url("/a")))
        await eventually("페이지") { tab.title == "글" && !tab.isLoading }
        async let started: Void = reader.start(tab)
        // 시작하기 전에 멈추면 멈출 것이 없다. 바쁠 때는 한 번 비켜 주는 것으로 모자란다.
        while reader.state != .preparing { await Task.yield() }
        reader.stop(for: tab.webView)
        await started
        #expect(try await left() == "undefined")
        #expect(reader.state == .idle && speech.spoken.isEmpty)
        // 문장이 끝나는 순간에 멈추면 이어 읽을 때 다음 문장부터 읽는다.
        await reader.start(tab)
        await eventually("첫 문장") { speech.spoken.count == 1 }
        reader.toggle()
        speech.finish()
        #expect(reader.state == .paused && reader.index == 1)
        reader.toggle()
        await eventually("다음 문장") { speech.spoken.count == 2 }
        // 페이지가 본문을 지우면 까닭을 알린다.
        _ = try await tab.webView.callAsyncJavaScript("document.querySelector('main').remove()", contentWorld: .page)
        speech.finish()
        await eventually("멈춤") { reader.state == .idle }
        #expect(reader.problem?.text.contains("바뀌어") == true)
    }
}
