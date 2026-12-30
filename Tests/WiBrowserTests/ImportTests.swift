import Foundation
import SQLite3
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
        #expect(store.bookmarks.add(try await BookmarkImport.read(sources[0].files)) == .init(new: 2))
        #expect(store.bookmarks.items.map(\.title) == ["내 것", "나", "다"], "있던 것은 그대로, 웹 주소만")
        #expect(store.bookmarks.items.map(\.folder) == [[], ["폴더"], []])
        #expect(store.bookmarks.items[1].url.absoluteString == "https://b.example/", "주소에 든 비밀번호는 뺀다")
        #expect(store.bookmarks.add(try await BookmarkImport.read(sources[1].files)) == .init())
        #expect(Bookmarks(paths: paths).items.count == 3, "저장된다")
    }

    @Test func 켜져_있는_파이어폭스의_북마크도_가져온다() async throws {
        let support = URL(filePath: NSTemporaryDirectory() + "wi-" + UUID().uuidString), firefox = support.appending(path: "Firefox")
        defer { try? FileManager.default.removeItem(at: support) }
        for name in ["old", "main", "a1b2.새것"] { try FileManager.default.createDirectory(at: firefox.appending(path: "Profiles/\(name)"), withIntermediateDirectories: true) }
        try """
            [Profile1]
            Name=일 [옛것]
            Path=Profiles/old

            [Profile0]
            Name=default-release
            Path=Profiles/main

            [Install1]
            Default=Profiles/main
            """.write(to: firefox.appending(path: "profiles.ini"), atomically: true, encoding: .utf8)
        let file = firefox.appending(path: "Profiles/main/places.sqlite")
        for name in ["old", "a1b2.새것"] { try Data().write(to: firefox.appending(path: "Profiles/\(name)/places.sqlite")) }
        // 닫지 않고 둔다. 파이어폭스가 켜져 있을 때처럼 새 북마크는 -wal에만 있다.
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try #require(sqlite3_open(file.path, &database) == SQLITE_OK)
        let made = sqlite3_exec(database, """
            PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0;
            CREATE TABLE moz_places(id INTEGER PRIMARY KEY, url TEXT);
            CREATE TABLE moz_bookmarks(id INTEGER PRIMARY KEY, type INTEGER, fk INTEGER, parent INTEGER, position INTEGER, title TEXT, guid TEXT);
            INSERT INTO moz_places VALUES (1,'https://a.example/'),(2,'https://b.example/'),(3,'https://c.example/'),(4,'https://visited.example/'),(5,'place:sort=8');
            INSERT INTO moz_bookmarks VALUES (1,2,NULL,0,0,'','root________'),(2,2,NULL,1,0,'menu','menu________'),(3,2,NULL,1,1,'toolbar','toolbar_____'),
              (4,2,NULL,1,2,'tags','tags________'),(10,1,3,2,0,'다','x1'),(11,1,2,12,0,'나','x2'),(12,2,NULL,3,1,'폴더','x3'),(13,1,1,3,0,'가','x4'),
              (14,2,NULL,4,0,'태그','x5'),(15,1,1,14,0,NULL,'x6'),(16,1,5,3,2,'자주 가는 곳','x7');
            CREATE TABLE moz_keywords(id INTEGER PRIMARY KEY, keyword TEXT, place_id INTEGER, post_data TEXT);
            INSERT INTO moz_keywords VALUES (1,'Home',1,NULL),(2,'보냄',2,'a=1');
            """, nil, nil, nil)
        try #require(made == SQLITE_OK)
        let sources = BookmarkImport.sources(in: support)
        #expect(sources.map(\.name) == ["Firefox", "Firefox · 일 [옛것]", "Firefox · 새것"], "쓰는 프로필이 앞에, 적히지 않은 것도")
        let left = FileManager.default.temporaryDirectory.appending(path: "wi-import-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: left, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.creationDate: Date.now.addingTimeInterval(-3600)], ofItemAtPath: left.path)
        #expect(store.bookmarks.add(try await BookmarkImport.read(sources[0].files)) == .init(new: 3))
        #expect(store.bookmarks.items.map(\.folder) == [[], ["폴더"], []], "도구 모음 자체는 폴더가 아니다")
        #expect(store.bookmarks.items.map(\.title) == ["가", "나", "다"], "방문만 한 곳과 태그는 빼고 도구 모음부터")
        #expect(store.bookmarks.items.map(\.keyword) == ["home", nil, nil], "글을 보내는 키워드는 뺀다")
        store.bookmarks.setKeyword(URL(string: "https://a.example/")!, nil)
        #expect(store.bookmarks.add(try await BookmarkImport.read(sources[0].files)) == .init(keyed: 1), "이미 가져온 북마크에도 채운다")
        #expect(!FileManager.default.fileExists(atPath: left.path), "앱이 꺼져 남았던 사본을 치운다")
        await #expect(throws: (any Error).self) { try await BookmarkImport.read(sources[1].files) }
    }

    @Test func AI_브라우저의_북마크도_찾는다() throws {
        let support = URL(filePath: NSTemporaryDirectory() + "wi-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: support) }
        for path in ["BrowserClaw", "BrowserOS", "Dia/User Data", "Comet"] {
            let folder = support.appending(path: path + "/Default")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try "{}".write(to: folder.appending(path: "Bookmarks"), atomically: true, encoding: .utf8)
        }
        #expect(Set(BookmarkImport.sources(in: support).map(\.name)) == ["BrowserOS neo", "BrowserOS", "Dia", "Comet"])
    }

    @Test func 내보낸_HTML의_북마크를_가져온다() {
        let text = """
            <!DOCTYPE NETSCAPE-Bookmark-file-1><DL><p><DT><H3>폴더</H3><DL><p>
            <DT><A HREF="https://a.example/?x=1&amp;y=2" ADD_DATE="1" ICON="data:image/png;base64,AA">Q&amp;A &#39;모음&#x27; &lt;1&gt;</A>
            <dt><a add_date="2" href="https://b.example/" SHORTCUTURL="b&amp;b">둘
            줄</a><DT><A HREF="place:sort=8">최근</A></DL></DL>
            """
        let items = BookmarkImport.html(text)
        #expect(items.map(\.title) == ["Q&A '모음' <1>", "둘\n줄", "최근"])
        #expect(items[0].url.absoluteString == "https://a.example/?x=1&y=2")
        #expect(items.map(\.keyword) == [nil, "b&b", nil])
        #expect(store.bookmarks.add(items) == .init(new: 2))
        #expect(store.bookmarks.items.allSatisfy { $0.folder == ["폴더"] })
        #expect(BookmarkImport.html("그냥 글").isEmpty)
    }

    @Test func 다른_앱의_링크는_새_탭에_열고_웹_주소만_받는다() async throws {
        let server = try await TestServer(["/": (html, "<title>링크</title>")])
        let mine = store.open(nil, select: true)
        browser.openFromOtherApp([URL(string: "file:///etc/hosts")!, URL(string: "javascript:alert(1)")!])
        #expect(store.tabs.count == 2 && store.selected === mine)
        browser.openFromOtherApp([server.url("/")])
        defer { browser.window.orderOut(nil) }
        #expect(store.tabs.count == 3 && store.selected !== mine && store.selected?.rules.belongsToUser == true)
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
        #expect(release["CFBundleDisplayName"] as? String == "WiBrowser", "파일 이름과 같아야 ko.lproj의 이름이 보인다")
        #expect(try plist("Info-Debug.plist") == release)
    }
}
