import Foundation
import Testing
@testable import WiBrowser

/// 주소창에 북마크의 키워드나 이름을 쳐서 바로 가기.
extension BrowserTests {
    @Test func 키워드나_이름을_치면_북마크로_바로_간다() async throws {
        let server = try await TestServer(["/pi": (html, "<title>서버</title>"), "/b": (html, "<title>둘</title>")])
        let bookmarks = store.bookmarks, pi = server.url("/pi"), b = server.url("/b")
        bookmarks.put(pi, title: "라즈베리파이", in: ["집"])
        bookmarks.put(b, title: "Home", in: [])
        browser.go(" home ")
        await eventually("이름") { store.selected?.title == "둘" }
        browser.askName = { _, _ in "HOME" }
        browser.setKeyword(bookmarks[pi]!)
        await eventually("키워드") { bookmarks[pi]?.keyword == "home" }
        browser.go("home")
        await eventually("키워드가 이름보다 먼저") { store.selected?.title == "서버" }
        #expect(Suggestion.find("home", history: store.history, bookmarks: bookmarks).first?.url == pi, "갈 곳이 맨 앞에 보인다")
        var off = Preferences.Values()
        off.suggestsBookmarks = false
        #expect(Suggestion.find("home", history: History(paths: paths), bookmarks: bookmarks, uses: off).map(\.url) == [pi])
        #expect(bookmarks.rows(matching: "home").count == 2)
        #expect(Bookmarks(paths: paths)[pi]?.keyword == "home", "저장된다")
    }

    @Test func 주소와_물음표와_겹치는_이름은_북마크로_가지_않는다() {
        let bookmarks = store.bookmarks, a = URL(string: "https://a.example/")!, b = URL(string: "https://b.example/")!
        bookmarks.put(a, title: "naver.com", in: [])
        bookmarks.put(b, title: "뉴스", in: [])
        func url(_ text: String) -> URL? { AddressInput.url(from: text) { bookmarks.named($0)?.url } }
        #expect(url("naver.com")?.host() == "naver.com")
        #expect(url("뉴스") == b && url("? 뉴스")?.host() == "www.google.com" && url("뉴스 속보")?.host() == "www.google.com")
        bookmarks.rename(a, "뉴스")
        #expect(url("뉴스")?.host() == "www.google.com", "같은 이름이 둘이면 고르지 않는다")
        #expect(["a.b", "a b", "", "a/b", "localhost", "?a"].allSatisfy { Bookmarks.keyword(from: $0) == nil })
    }

    @Test func 키워드는_하나의_북마크만_쓰고_옮기기_전에_묻는다() async {
        let bookmarks = store.bookmarks, a = URL(string: "https://a.example/")!, b = URL(string: "https://b.example/")!
        bookmarks.put(a, title: "가", in: [])
        bookmarks.put(b, title: "나", in: [])
        bookmarks.setKeyword(a, "home")
        browser.askName = { _, _ in "home" }
        var asked = 0
        browser.confirm = { _, _, _ in asked += 1; return asked > 1 }
        browser.setKeyword(bookmarks[b]!)
        await eventually("물음") { asked == 1 }
        #expect(bookmarks[a]?.keyword == "home" && bookmarks[b]?.keyword == nil)
        browser.setKeyword(bookmarks[b]!)
        await eventually("옮김") { bookmarks[b]?.keyword == "home" }
        #expect(bookmarks[a]?.keyword == nil)
        browser.askName = { _, _ in "a.b" }
        browser.setKeyword(bookmarks[b]!)
        await eventually("안내") { browser.notice?.text.contains("띄어쓰기") == true }
        #expect(bookmarks[b]?.keyword == "home")
    }
}
