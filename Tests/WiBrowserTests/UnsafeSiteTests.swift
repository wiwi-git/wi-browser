import Foundation
import Testing
import WebKit
import WiProtocol

@testable import WiBrowser

/// 사기 사이트 경고와 암호화되지 않은 연결. 실제 신고 목록은 인터넷이 필요해, WebKit이 보내는 알림을 흉내 낸다.
extension BrowserTests {
    /// WebKit처럼 이름으로 찾아 부른다.
    private func warn(_ tab: Tab) throws {
        let delegate = try #require(tab.webView.uiDelegate as? NSObject)
        let selector = NSSelectorFromString("_webViewDidShowSafeBrowsingWarning:")
        try #require(delegate.responds(to: selector))
        delegate.perform(selector, with: tab.webView)
    }

    @Test func 신고된_사이트는_AI가_읽거나_누르지_못한다() async throws {
        let session = trusted(7)
        let (router, page, server) = try await open("""
            <button onclick="o.textContent='눌림'">보통</button><input aria-label=칸><p id=o>없음</p><a href="/file">받기</a>
            """, session, extra: [
                "/safe": (html, "<p>안전한 글</p>"), "/file": ("Content-Type: application/zip\r\nContent-Disposition: attachment; filename=a.zip", "x"),
            ])
        let button = try ref(page, "보통"), field = try ref(page, "칸"), tab = try #require(session.currentTab)
        try warn(tab)
        let calls: [(String, [String: any Sendable])] = [
            ("snapshot", [:]), ("screenshot", [:]), ("find", ["pattern": "없음"]), ("click", ["ref": button]),
            ("click_at", ["x": 20.0, "y": 20.0]), ("hover", ["ref": button]), ("type", ["ref": field, "text": "비밀"]),
            ("press", ["key": "Enter"]), ("read_text", [:]), ("wait_for", ["text": "없음"]), ("fill_form", ["fields": [ToolArguments.Field(ref: field, value: "비밀")]]), ("scroll", ["direction": "down"]),
        ]
        for (tool, values) in calls {
            let done = await call(router, session, tool, values)
            #expect(done.isError && done.text.contains("unsafe_site"), "\(tool): \(done.text)")
        }
        #expect(try await script(session, "return o.textContent + document.querySelector('input').value") == "없음")
        // 끝나지 않은 이동으로는 풀리지 않는다.
        tab.webView.load(URLRequest(url: server.url("/file")))
        try await Task.sleep(for: .milliseconds(500))
        #expect(tab.page.isUnsafe)
        let safe = await call(router, session, "navigate", ["url": server.url("/safe").absoluteString])
        #expect(safe.text.contains("안전한 글"), "\(safe.text)")
    }

    @Test func 신고된_사이트에서_돌아갈_곳이_없어도_나간다() async throws {
        let server = try await TestServer(["/": (html, "<title>처음</title>"), "/bad": (html, "<title>사기</title>")])
        let alone = store.open(server.url("/bad"), select: true)
        await eventually("열림") { alone.title == "사기" }
        try warn(alone)
        alone.page.leaveUnsafe()
        await eventually("빈 페이지로") { alone.url?.absoluteString == "about:blank" && !alone.page.isUnsafe }

        let tab = store.open(server.url("/"), select: true)
        await eventually("열림") { tab.title == "처음" }
        tab.webView.load(URLRequest(url: server.url("/bad")))
        await eventually("이동") { tab.title == "사기" }
        try warn(tab)
        browser.back()
        await eventually("앞 페이지로") { tab.title == "처음" && !tab.page.isUnsafe }
    }

    /// WebKit은 경고를 먼저 보내고, 그 뒤에 신고된 페이지를 연다.
    @Test func 경고_뒤에_열린_신고된_페이지도_막는다() async throws {
        let server = try await TestServer(["/": (html, "<title>처음</title>"), "/bad": (html, "<title>사기</title>")], delay: 0.5)
        let tab = store.open(server.url("/"), select: true)
        await eventually("열림") { tab.title == "처음" }
        tab.webView.load(URLRequest(url: server.url("/bad")))
        await eventually("응답 전") { tab.webView.url?.path == "/bad" }
        try warn(tab)
        #expect(tab.title == "처음")
        await eventually("신고된 페이지가 열림") { tab.title == "사기" && !tab.isLoading }
        #expect(tab.page.isUnsafe)
        tab.page.leaveUnsafe()
        await eventually("나감") { tab.webView.url == server.url("/") && !tab.page.isUnsafe }
    }

    @Test func 밖으로_나가는_HTTP만_주의한다() throws {
        for (text, warns) in [
            ("http://example.com/a", true), ("HTTP://example.com", true), ("http://localhost.example.com", true),
            ("https://example.com", false), ("http://localhost:3000", false), ("http://app.localhost", false),
            ("http://127.0.0.1:8080", false), ("http://[::1]:80/", false), ("about:blank", false),
        ] {
            #expect(try #require(URL(string: text)).isUnencrypted == warns, "\(text)")
        }
    }
}
