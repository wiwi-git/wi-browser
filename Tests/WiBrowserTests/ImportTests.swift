import Foundation
import Testing

@testable import WiBrowser

/// 다른 브라우저의 북마크와, 다른 앱에서 온 링크.
extension BrowserTests {
    @Test func 크롬_형식의_북마크를_프로필마다_찾아_가져온다() async throws {
        let support = URL(filePath: NSTemporaryDirectory() + "wi-" + UUID().uuidString), chrome = support.appending(path: "Google/Chrome")
        defer { try? FileManager.default.removeItem(at: support) }
        let bookmarks = """
            {"checksum":"x","version":1,"roots":{"other":{"type":"folder","name":"기타","children":[{"type":"url","name":"다","url":"https://c.example/"}]},
            "bookmark_bar":{"type":"folder","name":"바","children":[{"type":"url","name":"가","url":"https://a.example/"},
              {"type":"folder","name":"폴더","children":[{"type":"url","name":"나","url":"https://kim:pw@b.example/"},{"type":"url","name":"설정","url":"chrome://settings/"},{"type":"url","name":"스크립트","url":"javascript:alert(1)"}]}]},
            "synced":{"type":"folder","name":"휴대폰"}}}
            """
        for profile in ["Default", "Profile 2"] {
            let folder = chrome.appending(path: profile)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try bookmarks.write(to: folder.appending(path: "Bookmarks"), atomically: true, encoding: .utf8)
        }
        try #"{"profile":{"info_cache":{"Default":{"name":"회사"}}}}"#.write(to: chrome.appending(path: "Local State"), atomically: true, encoding: .utf8)
        let sources = BookmarkImport.sources(in: support)
        #expect(sources.map(\.name) == ["Chrome · 회사", "Chrome · Profile 2"])
        #expect(BookmarkImport.sources(in: support.appending(path: "없음")).isEmpty)

        store.bookmarks.toggle(URL(string: "https://a.example/")!, title: "내 것")
        #expect(store.bookmarks.add(try await BookmarkImport.read(sources[0].files)) == 2)
        #expect(store.bookmarks.items.map(\.title) == ["내 것", "나", "다"], "있던 것은 그대로, 웹 주소만")
        #expect(store.bookmarks.items[1].url.absoluteString == "https://b.example/", "주소에 든 비밀번호는 뺀다")
        #expect(store.bookmarks.add(try await BookmarkImport.read(sources[1].files)) == 0)
        #expect(Bookmarks(paths: paths).items.count == 3, "저장된다")
    }

    @Test func 내보낸_HTML의_북마크를_가져온다() {
        let text = """
            <!DOCTYPE NETSCAPE-Bookmark-file-1><DL><p><DT><H3>폴더</H3><DL><p>
            <DT><A HREF="https://a.example/?x=1&amp;y=2" ADD_DATE="1" ICON="data:image/png;base64,AA">Q&amp;A &#39;모음&#x27; &lt;1&gt;</A>
            <dt><a add_date="2" href="https://b.example/">둘
            줄</a><DT><A HREF="place:sort=8">최근</A></DL></DL>
            """
        let items = BookmarkImport.html(text)
        #expect(items.map(\.title) == ["Q&A '모음' <1>", "둘\n줄", "최근"])
        #expect(items[0].url.absoluteString == "https://a.example/?x=1&y=2")
        #expect(store.bookmarks.add(items) == 2)
        #expect(BookmarkImport.html("그냥 글").isEmpty)
    }

    @Test func 다른_앱의_링크는_새_탭에_열고_웹_주소만_받는다() async throws {
        let server = try await TestServer(["/": (html, "<title>링크</title>")])
        let mine = store.selected!
        browser.openFromOtherApp([URL(string: "file:///etc/hosts")!, URL(string: "javascript:alert(1)")!])
        #expect(store.tabs.count == 1 && store.selected === mine)
        browser.openFromOtherApp([server.url("/")])
        defer { browser.window.orderOut(nil) }
        #expect(store.tabs.count == 2 && store.selected !== mine && store.selected?.rules.belongsToUser == true)
        await eventually("열림") { store.selected?.title == "링크" }
    }

    @Test func 깨진_북마크_파일도_빨리_읽고_모르는_값은_건너뛴다() throws {
        let start = Date.now
        let unclosed = String(repeating: "<A HREF=\"https://a.example/\">글 ", count: 20000), broken = String(repeating: "<a ", count: 20000)
        #expect(BookmarkImport.html(unclosed).count == 20000)
        #expect(BookmarkImport.html(broken).isEmpty)
        #expect(Date.now.timeIntervalSince(start) < 5)
        #expect(BookmarkImport.html("<a class=x href='https://b.example/'>나</a>").map(\.title) == ["나"])
        let odd = #"{"roots":{"sync_transaction_version":"9","other":{"children":[3,{"name":"가","url":"https://a.example/"}]}}}"#
        #expect(try BookmarkImport.chromium(Data(odd.utf8)).map(\.title) == ["가"])
        #expect(throws: (any Error).self) { try BookmarkImport.chromium(Data("{".utf8)) }
    }

    /// 개발용 앱은 링크를 받지 않는 것 말고는 배포용과 같아야 한다.
    @Test func 개발용_설정은_링크만_빼고_같다() throws {
        let scripts = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../scripts")
        func plist(_ name: String) throws -> NSMutableDictionary {
            NSMutableDictionary(dictionary: try NSDictionary(contentsOf: scripts.appending(path: name), error: ()))
        }
        let release = try plist("Info.plist")
        #expect(release["CFBundleURLTypes"] != nil)
        release.removeObject(forKey: "CFBundleURLTypes")
        #expect(try plist("Info-Debug.plist") == release)
    }
}
