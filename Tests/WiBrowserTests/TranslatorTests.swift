import AppKit
import Foundation
import Testing
import WebKit
import WiProtocol

@testable import WiBrowser

/// 번역 패널. 구글에는 접속하지 않고, 주소를 시험 서버로 바꿔 본다.
extension BrowserTests {
    private func value(_ name: String, _ url: URL?) -> String? {
        url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first { $0.name == name }?.value
    }

    @Test func 번역할_말은_글과_다른_말로_고르고_긴_글은_자른다() {
        let home = URL(string: "https://translate.google.com/")!
        func target(_ text: String, _ chosen: String? = nil, _ mine: String = "ko-KR") -> String? {
            value("tl", Translator.address(home, text: text, chosen: chosen, mine: mine).0)
        }
        let korean = "오늘은 날씨가 참 좋습니다.", english = "The weather is very nice today.", japanese = "今日はとても天気がいいですね。"
        #expect(target("") == "ko" && target(english) == "ko" && target(japanese) == "ko" && target(korean) == "en")
        #expect(target(korean, "ja") == "ja" && target(japanese, "ja") == "ko" && target("", nil, "zh-Hant-TW") == "zh-TW")
        let (url, isCut) = Translator.address(home, text: "1+1 & 2 = 3 #x", chosen: nil, mine: "ko")
        #expect(value("text", url) == "1+1 & 2 = 3 #x" && url.absoluteString.contains("1%2B1") && !isCut)
        let long = Translator.address(home, text: String(repeating: "가😀", count: 3000), chosen: nil, mine: "ko")
        #expect(long.isCut && long.0.absoluteString.utf8.count <= Translator.longest && long.0.absoluteString.utf8.count > Translator.longest - 100)
    }

    @Test func 고른_글을_번역_패널로_보낸다() async throws {
        let server = try await TestServer([
            "/": (html, "<title>번역기</title>"),
            "/page": (html, "<title>글</title><p id=p>The weather is very nice today.</p><input id=s type=password value=hunter2>"),
        ])
        let translator = browser.translator, web = store.selected!.webView as! UserMenuWebView
        translator.home = server.url("/")
        web.load(URLRequest(url: server.url("/page")))
        await eventually("페이지") { store.selected?.title == "글" }
        browser.window.makeFirstResponder(web)
        #expect(web.selectedText == nil && !browser.translatorShown)
        let clipboard = NSPasteboard.general.changeCount
        // 비밀번호는 고르더라도 넘기지 않는다.
        _ = try await web.evaluateJavaScript("s.focus(); s.select(); 0")
        try await Task.sleep(for: .seconds(0.3))
        #expect(web.selectedText == nil)
        _ = try await web.evaluateJavaScript("s.blur(); getSelection().selectAllChildren(p); 0")
        await eventually("고른 글") { web.selectedText == "The weather is very nice today." }
        #expect(NSPasteboard.general.changeCount == clipboard)
        // 오른쪽 클릭 메뉴에는 고른 글이 있을 때, 곧 WebKit이 복사를 넣었을 때만 나온다.
        let event = NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: browser.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)!
        let empty = NSMenu(), menu = NSMenu()
        menu.addItem(withTitle: "복사", action: nil, keyEquivalent: "").identifier = .init("WKMenuItemIdentifierCopy")
        web.willOpenMenu(empty, with: event)
        web.willOpenMenu(menu, with: event)
        #expect(empty.items.isEmpty && menu.items.map(\.title) == ["복사", "고른 글 번역"])
        menu.performActionForItem(at: 1)
        await eventually("번역기") { translator.webView.title == "번역기" }
        #expect(browser.translatorShown && value("text", translator.webView.url) == "The weather is very nice today.")
        // 탭이 아니라 AI와 방문 기록에 나오지 않고, 쿠키도 내 탭과 나눈다.
        #expect(store.tabs.count == 1 && !store.history.visits.contains { $0.url.query()?.contains("text=") == true })
        #expect(translator.webView.configuration.websiteDataStore !== web.configuration.websiteDataStore)
        #expect(!translator.webView.configuration.websiteDataStore.isPersistent)
        browser.toggleTranslator()
        #expect(!browser.translatorShown)
    }

    @Test func 번역_패널은_번역_밖의_주소를_열지_않는다() async throws {
        let server = try await TestServer(["/": (html, "<title>번역기</title><a id=a href='http://localhost:1/x'>밖</a>")])
        let translator = browser.translator
        translator.home = server.url("/")
        browser.toggleTranslator()
        await eventually("번역기") { translator.webView.title == "번역기" }
        _ = try await translator.webView.evaluateJavaScript("location.href = 'http://localhost:1/x'; 0")
        try await Task.sleep(for: .seconds(0.5))
        #expect(translator.webView.url?.host() == server.url("/").host() && translator.loadError == nil && store.tabs.count == 1)
        // 열지 못하면 이유와 다시 시도할 길을 보인다.
        translator.home = URL(string: "http://127.0.0.1:59999/")!
        translator.translate("hello")
        await eventually("오류") { translator.loadError != nil }
        translator.home = server.url("/")
        translator.retry()
        await eventually("다시") { translator.loadError == nil && translator.webView.title == "번역기" && !translator.webView.isLoading }
        // 번역하려던 글을 잃지 않고, 실패한 이동을 사용자가 고른 말로 여기지 않는다.
        #expect(value("text", translator.webView.url) == "hello")
        let mine = value("tl", translator.webView.url)
        translator.translate("안녕하세요. 오늘은 날씨가 참 좋습니다.")
        await eventually("한국어") { value("text", translator.webView.url)?.hasPrefix("안녕") == true && !translator.webView.isLoading }
        translator.home = URL(string: "http://127.0.0.1:59999/")!
        translator.translate("The weather is very nice today.")
        await eventually("또 오류") { translator.loadError != nil }
        translator.home = server.url("/")
        translator.retry()
        await eventually("영어") { value("text", translator.webView.url)?.hasPrefix("The") == true && !translator.webView.isLoading }
        translator.translate("今日はとても天気がいいですね。")
        await eventually("일본어") { value("text", translator.webView.url)?.hasPrefix("今日") == true && !translator.webView.isLoading }
        #expect(value("tl", translator.webView.url) == mine)
        // 새 탭으로 옮길 때 글은 빼 방문 기록에 남지 않게 한다.
        browser.openTranslatorInTab()
        await eventually("새 탭") { store.selected?.title == "번역기" && store.selected?.isLoading == false }
        #expect(value("tl", store.selected?.url) == mine && value("text", store.selected?.url) == nil)
        #expect(!store.history.visits.contains { $0.url.query()?.contains("text=") == true })
    }
}
