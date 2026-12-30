import AppKit
import Foundation
import SwiftUI
import Testing
import WebKit
import WiProtocol

@testable import WiBrowser

@MainActor private final class Silent: Speech {
    var spoken: [String] = []
    var done: (@MainActor () -> Void)?
    func speak(_ text: String, language: String, speed: SpeechSpeed, done: @escaping @MainActor () -> Void) { spoken.append(text); self.done = done }
    func pause() {}
    func resume() {}
    func stop() { done = nil }
}

/// 하지 못한 일을 눈에 보이게 알리는 것과, 여러 탭과 긴 글에서의 읽기.
extension BrowserTests {
    private func load(_ url: URL, _ title: String, in tab: WiBrowser.Tab) async {
        tab.webView.load(URLRequest(url: url))
        await eventually("페이지") { tab.title == title && !tab.isLoading }
    }

    @Test func 하지_못한_이유를_글로_보인다() async throws {
        browser.toggleBookmark()
        #expect(browser.notice?.text.contains("북마크") == true)
        let first = browser.notice
        browser.toggleBookmark()
        #expect(browser.notice != nil && browser.notice != first, "다시 눌러도 새로 알린다")
        browser.translateSelection()
        #expect(browser.notice?.text.contains("번역할 글") == true)
        browser.go("  ")
        #expect(browser.notice?.text.contains("주소") == true)
        #expect(Notice("짧은 글").duration == .seconds(8) && Notice(String(repeating: "가", count: 60)).duration == .seconds(15))
        await store.reader.open(store.selected!)
        let problem = store.reader.problem
        await store.reader.open(store.selected!)
        #expect(problem != nil && store.reader.problem != problem)
    }

    @Test func 다른_탭에서_누르면_그_탭을_읽는다() async throws {
        let server = try await TestServer([
            "/a": (html, "<!doctype html><title>가</title><article><p>첫째 탭의 글이다.</p></article>"),
            "/b": (html, "<!doctype html><title>나</title><article><p>둘째 탭의 글이다.</p></article>"),
        ])
        let voice = Silent(), readAloud = store.readAloud, a = store.selected!
        readAloud.speech = voice
        await load(server.url("/a"), "가", in: a)
        browser.readAloud()
        await eventually("가 읽기") { voice.spoken.last == "첫째 탭의 글이다." }
        #expect(readAloud.isOn(a) && readAloud.title == "가")
        // 빈 새 탭에서는 읽던 것을 멈추고 잇는다.
        let b = store.open(nil, select: true)
        browser.readAloud()
        #expect(readAloud.state == .paused && readAloud.isOn(a) && !readAloud.isOn(b))
        await load(server.url("/b"), "나", in: b)
        browser.readAloud()
        await eventually("나 읽기") { voice.spoken.last == "둘째 탭의 글이다." }
        #expect(readAloud.isOn(b) && !readAloud.isOn(a))
        readAloud.stop()
        // 찾는 사이에 다시 누르면 그만둔다.
        Task { await readAloud.start(b) }
        while readAloud.state == .idle { await Task.yield() }
        #expect(readAloud.state == .preparing)
        browser.readAloud()
        #expect(readAloud.state == .idle && readAloud.problem == nil)
    }

    @Test func 아주_긴_글은_고른_곳부터_읽고_잘렸다고_알린다() async throws {
        let body = (0..<7000).map { "<p id=p\($0)>문단 \($0)</p>" }.joined()
        let server = try await TestServer(["/a": (html, "<!doctype html><title>긴 글</title><article>\(body)</article>")])
        let tab = store.selected!
        await load(server.url("/a"), "긴 글", in: tab)
        var article = try await ArticleScript.article(in: tab.webView)
        #expect(article.blocks.count == 5000 && article.start == 0 && article.isCut)
        _ = try await tab.webView.callAsyncJavaScript("const t = document.getElementById('p6000').firstChild; getSelection().setBaseAndExtent(t, 0, t, 2)", contentWorld: .page)
        article = try await ArticleScript.article(in: tab.webView)
        #expect(article.blocks[article.start] == "문단 6000" && !article.isCut)
        #expect(await ArticleScript.mark(NSRange(location: 0, length: 2), block: article.start, token: article.token, in: tab.webView))

        // 문장으로 나누는 동안에도 창은 움직인다.
        let long = Array(repeating: "이 문단은 말을 알아내야 할 만큼 길게 쓴 글이다. 그래서 하나씩 따로 살펴본다.", count: 1500)
        var worst = Duration.zero
        let work = Task.detached { ReadAloud.sentences(long, page: "ko").count }
        let ticks = Task { @MainActor in
            while !Task.isCancelled {
                let before = ContinuousClock.now
                try? await Task.sleep(for: .milliseconds(5))
                worst = max(worst, ContinuousClock.now - before)
            }
        }
        #expect(await work.value == 3000)
        ticks.cancel()
        #expect(worst < .milliseconds(500), "\(worst)")
    }

    @Test func 페이지가_거듭_지우면_크게_보기를_깨끗이_끝낸다() async throws {
        let text = String(repeating: "본문을 본문답게 길게 만드는 문장입니다. ", count: 40)
        let server = try await TestServer(["/a": (html, "<!doctype html><title>글</title><article><p>\(text)</p></article>")])
        let tab = store.selected!
        await load(server.url("/a"), "글", in: tab)
        await store.reader.open(tab)
        #expect(tab.readerURL != nil)
        _ = try await tab.webView.callAsyncJavaScript("""
            for (let i = 0; i < 8; i++) { document.querySelector('wi-reader')?.remove(); await new Promise(r => setTimeout(r, 30)); }
            """, contentWorld: .page)
        await eventually("끝냄") { tab.readerURL == nil }
        #expect(store.reader.problem?.text.contains("다시 그려") == true)
        let left = try await tab.webView.callAsyncJavaScript(
            "return getComputedStyle(document.documentElement).overflowY + !!document.querySelector('wi-reader')", contentWorld: .page) as? String
        #expect(left == "visiblefalse")
        // 스스로 닫을 때는 이유를 알리지 않는다.
        store.reader.dismissProblem()
        await store.reader.open(tab)
        store.reader.close(tab)
        try await Task.sleep(for: .milliseconds(200))
        #expect(store.reader.problem == nil && tab.readerURL == nil)
    }

    /// 좁은 창에서는 막대가 두 줄이 되고, 긴 힌트는 버튼을 덮지 않는다.
    @Test func 막대와_힌트가_자리에_맞는다() async throws {
        func size(_ view: some View, width: CGFloat) -> CGSize {
            ImageRenderer(content: view.environment(browser.hints).frame(width: width)).nsImage?.size ?? .zero
        }
        let bar = BarRows { ForEach(0..<4) { IconButton("xmark", "버튼 \($0)") {} } } choices: { Text("고르는 칸").frame(width: 170) }
        #expect(size(bar, width: 500).height < 70 && size(bar, width: 218).height > size(bar, width: 500).height + 15)
        let notice = NoticeBar(notice: Notice("이 페이지에서 본문을 찾지 못했습니다. 대신 ⌘+로 확대해 보세요.")) {}
        #expect(size(notice, width: 218).height > size(notice, width: 600).height)
    }
}
