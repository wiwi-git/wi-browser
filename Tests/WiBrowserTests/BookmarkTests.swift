import AppKit
import Testing

@testable import WiBrowser

/// 북마크 폴더와 옆 패널.
extension BrowserTests {
    private func url(_ name: String) -> URL { URL(string: "https://\(name).example/")! }
    /// 폴더는 `/`, 페이지는 들인 만큼 `-`를 붙여 보이는 차례대로.
    private func shown(_ bookmarks: Bookmarks, _ query: String = "") -> [String] {
        bookmarks.rows(matching: query).map { row in
            switch row {
            case .folder(let folder, let count): folder.joined(separator: "/") + "/ \(count)"
            case .page(let page, let depth): String(repeating: "-", count: depth) + page.title
            }
        }
    }

    @Test func 북마크를_폴더에_담고_옮기고_폴더를_없앤다() {
        let bookmarks = store.bookmarks
        for name in ["c", "b", "a"] { bookmarks.toggle(url(name), title: name) }
        #expect(bookmarks.addFolder(" 여행 ") == ["여행"] && bookmarks.addFolder("일본", in: ["여행"]) == ["여행", "일본"])
        #expect(bookmarks.addFolder("  ") == nil)
        bookmarks.put(url("a"), title: "", in: ["여행"])
        bookmarks.put(url("b"), title: "", in: ["여행", "일본"])
        #expect(shown(bookmarks) == ["여행/ 2", "여행/일본/ 1", "-a", "c"], "만들면서 연 폴더는 펼쳐 있다")
        #expect(shown(bookmarks, "b") == ["b"], "찾을 때는 접힌 폴더의 것도 나온다")
        bookmarks.open(["여행", "일본"])
        #expect(Bookmarks(paths: paths).items.map(\.folder) == [["여행"], ["여행", "일본"], []], "저장된다")

        #expect(!bookmarks.move(["여행"], to: ["여행", "일본", "여행"]), "자기 안으로는 옮기지 못한다")
        #expect(bookmarks.rename(["여행"], "휴가"))
        #expect(shown(bookmarks) == ["휴가/ 2", "휴가/일본/ 1", "--b", "-a", "c"], "이름을 바꿔도 펼친 채다")
        #expect(bookmarks.move(["휴가", "일본"], to: ["일본"]))
        #expect(bookmarks.dissolve(["휴가"]))
        #expect(shown(bookmarks) == ["일본/ 1", "-b", "a", "c"])
        // 같은 이름이 있으면 합친다.
        bookmarks.put(url("c"), title: "", in: ["나라"])
        #expect(bookmarks.rename(["나라"], "일본") && bookmarks.folders == [["일본"]] && bookmarks.count(in: ["일본"]) == 2)
        #expect(bookmarks.removeAll(in: ["일본"]) && shown(bookmarks) == ["a"] && Bookmarks(paths: paths).folders.isEmpty)
    }

    @Test func 폴더가_없던_때의_파일을_읽고_다시_가져오면_폴더를_찾아_준다() throws {
        try paths.prepare()
        try #"[{"url":"https://a.example/","title":"가"},{"url":"https://b.example/","title":"나"}]"#.write(toFile: paths.bookmarks, atomically: true, encoding: .utf8)
        let bookmarks = Bookmarks(paths: paths)
        #expect(bookmarks.items.map(\.title) == ["가", "나"])
        bookmarks.put(url("b"), title: "", in: ["내 폴더"])
        let added = bookmarks.add([(url("a"), "가", ["일", "회의"]), (url("b"), "나", ["일"]), (url("c"), "다", []), (url("c"), "다", ["일"])])
        #expect(added == .init(new: 1, filed: 1))
        #expect(bookmarks.items.map(\.folder) == [["일", "회의"], ["내 폴더"], ["일"]], "내가 정리한 것은 그대로 둔다")
        #expect(bookmarks.folders == [["내 폴더"], ["일"], ["일", "회의"]])
    }

    @Test func 내보낸_파일의_폴더를_그대로_가져온다() {
        let items = BookmarkImport.html("""
            <DL><p><DT><H3 PERSONAL_TOOLBAR_FOLDER="true">북마크바</H3><DL><p><DT><A HREF="https://a.example/">가</A>
            <DT><H3 ADD_DATE="1">일 &amp; 집</H3><DL><p><DT><A HREF="https://b.example/">나</A><DT><H3>안</H3><DL><p><DT><A HREF="https://c.example/">다</A></DL><p></DL><p>
            <DT><A HREF="https://d.example/">라</A></DL><p><DT><H3>기타</H3><DL></DL><DT><A HREF="https://e.example/">마</A></DL>
            """)
        #expect(items.map(\.folder) == [[], ["일 & 집"], ["일 & 집", "안"], [], []])
        #expect(BookmarkImport.html("</DL></DL><A HREF='https://a.example/'>가</A>").count == 1, "짝이 맞지 않아도 읽는다")
    }

    @Test func 북마크_패널은_좁으면_탭_목록_자리를_쓰고_끌어다_놓으면_옮긴다() async throws {
        let bookmarks = store.bookmarks
        browser.window.setContentSize(NSSize(width: 1100, height: 600))
        browser.windowDidResize(Notification(name: NSWindow.didResizeNotification))
        browser.toggleBookmarks()
        #expect(browser.showsBookmarks && browser.sidebarShown)
        browser.window.setContentSize(NSSize(width: 700, height: 600))
        browser.windowDidResize(Notification(name: NSWindow.didResizeNotification))
        #expect(browser.showsBookmarks && !browser.sidebarShown)
        browser.toggleSidebar()
        #expect(!browser.showsBookmarks && browser.sidebarShown)

        browser.askName = { _, _ in "일" }
        browser.newBookmarkFolder(with: (url("a"), "가"))
        await eventually("새 폴더에 넣음") { bookmarks[url("a")]?.folder == ["일"] }
        #expect(browser.drop([url("a"), url("b")], into: []) && bookmarks.items.map(\.title) == ["b.example", "가"])
        #expect(bookmarks.items.allSatisfy { $0.folder.isEmpty })
        #expect(!browser.drop([URL(string: "javascript:alert(1)")!], into: ["일"]))
        browser.drop([url("b")], into: ["일"])
        browser.confirm = { _, _, _ in false }
        browser.removeAll(in: ["일"])
        try await Task.sleep(for: .milliseconds(100))
        #expect(bookmarks.items.count == 2, "묻고 지운다")
        browser.confirm = { _, _, _ in true }
        browser.removeAll(in: ["일"])
        await eventually("지움") { bookmarks.items.map(\.title) == ["가"] && bookmarks.folders.isEmpty }
    }
}
