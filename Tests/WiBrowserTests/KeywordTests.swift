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
        browser.askKeyword = { _, _ in "HOME" }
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
        func target(_ text: String) -> URL? { Suggestion.find(text, history: store.history, bookmarks: bookmarks).first { $0.isTarget }?.url }
        #expect(target("naver.com") == nil && target("? 뉴스") == nil && target("뉴스") == b, "제안이 가리키는 곳과 가는 곳이 같다")
        #expect(target("뉴스".decomposedStringWithCanonicalMapping) == b, "풀어 쓴 자모도 같은 말이다")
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
        browser.askKeyword = { _, _ in "home" }
        var asked = 0
        browser.confirm = { _, _, _ in asked += 1; return asked > 1 }
        browser.setKeyword(bookmarks[b]!)
        await eventually("물음") { asked == 1 }
        #expect(bookmarks[a]?.keyword == "home" && bookmarks[b]?.keyword == nil)
        browser.setKeyword(bookmarks[b]!)
        await eventually("옮김") { bookmarks[b]?.keyword == "home" }
        #expect(bookmarks[a]?.keyword == nil)
        browser.askKeyword = { _, _ in "a.b" }
        browser.setKeyword(bookmarks[b]!)
        await eventually("안내") { browser.notice?.text.contains("띄어쓰기") == true }
        #expect(bookmarks[b]?.keyword == "home")
        browser.askKeyword = { _, _ in "" }
        browser.setKeyword(bookmarks[b]!)
        await eventually("비우면 뺀다") { bookmarks[b]?.keyword == nil }
    }

    @Test func 가져온_키워드는_쓸_수_있는_것만_받고_나머지는_알린다() {
        func url(_ path: String) -> URL { URL(string: "https://a.example/" + path)! }
        store.bookmarks.put(url("1"), title: "가", in: [])
        store.bookmarks.put(url("2"), title: "나", in: [])
        store.bookmarks.setKeyword(url("1"), "home")
        let search = URL(string: "https://a.example/?q=%s")!
        let added = store.bookmarks.add([
            .init(url("1"), "가", [], keyword: "HOME"), .init(url("2"), "나", [], keyword: "둘"), .init(url("3"), "다", [], keyword: "home"),
            .init(url("4"), "라", [], keyword: "r/"), .init(search, "검색", [], keyword: "g"),
        ])
        #expect(added == .init(new: 3, keyed: 1, refused: 2))
        #expect(added?.summary == "3개를 가져왔습니다. 이미 있던 1개에 키워드를 채웠습니다. 키워드 2개는 이미 쓰는 것이거나 쓸 수 없는 말이어서 가져오지 않았습니다.")
        #expect(store.bookmarks.items.compactMap(\.keyword).sorted() == ["home", "둘"])
        let html = #"<A HREF="https://a.example/?q=%s" SHORTCUTURL="g">1</A><A HREF="https://b.example/" SHORTCUTURL="p" POST_DATA="x=1">2</A>"#
        #expect(BookmarkImport.html(html).map(\.keyword) == [nil, nil])
    }
}
