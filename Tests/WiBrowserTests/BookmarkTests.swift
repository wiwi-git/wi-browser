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
        let added = bookmarks.add([.init(url("a"), "가", ["일", "회의"]), .init(url("b"), "나", ["일"]), .init(url("c"), "다", []), .init(url("c"), "다", ["일"])])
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

    @Test func 이상한_북마크_파일도_잃지_않고_읽는다() throws {
        try paths.prepare()
        try #"{"items":[{"url":"https://a.example/","title":"가","folder":["일","안"]},{"url":"https://a.example/","title":"또"}],"folders":[]}"#
            .write(toFile: paths.bookmarks, atomically: true, encoding: .utf8)
        let bookmarks = Bookmarks(paths: paths)
        #expect(bookmarks.items.map(\.title) == ["가"] && bookmarks.folders == [["일"], ["일", "안"]])
        // 저장할 수 없으면 바꾸지 않는다. 바뀔 것이 없으면 저장하지 않는다.
        try FileManager.default.removeItem(atPath: paths.bookmarks)
        try FileManager.default.createDirectory(atPath: paths.bookmarks + "/x", withIntermediateDirectories: true)
        #expect(bookmarks.add([.init(url("a"), "", ["다른 곳"])]) == .init() && bookmarks.add([.init(url("b"), "", [])]) == nil)
        #expect(!bookmarks.move(["일"], to: ["집"]) && !bookmarks.dissolve(["일"]) && !bookmarks.removeAll(in: ["일"]) && !bookmarks.put(url("a"), title: "", in: []))
        #expect(bookmarks.items.map(\.folder) == [["일", "안"]] && bookmarks.folders.count == 2)
    }

    @Test func 안팎_이름이_같은_폴더와_안쪽까지_겹치는_폴더를_합친다() {
        let bookmarks = store.bookmarks
        bookmarks.put(url("a"), title: "a", in: ["가", "가"])
        #expect(bookmarks.dissolve(["가"]) && bookmarks.folders == [["가"]] && bookmarks.items[0].folder == ["가"])
        bookmarks.put(url("b"), title: "b", in: ["나", "안"])
        bookmarks.put(url("c"), title: "c", in: ["가", "안"])
        #expect(bookmarks.move(["나"], to: ["가"]) && bookmarks.folders == [["가"], ["가", "안"]] && bookmarks.count(in: ["가", "안"]) == 2)
    }

    @Test func 깨지거나_아주_깊은_내보낸_파일도_금방_읽는다() {
        let deep = String(repeating: "<DT><H3>폴더</H3><DL>", count: 4000) + String(repeating: "<A HREF=\"https://a.example/\">가</A>", count: 4000)
        let start = ContinuousClock.now, items = BookmarkImport.html(deep)
        #expect(items.count == 4000 && items.allSatisfy { $0.folder.count == BookmarkImport.deepest })
        #expect(ContinuousClock.now - start < .seconds(20))
        let quoted = BookmarkImport.html("""
            <DL><DT><H3>일</H3><DL><A HREF="javascript:x='<b></dl>'">나</A><A HREF="https://b.example/">다</A></DL>
            <DT><H3 UNFILED_BOOKMARKS_FOLDER="true">기타</H3><DL><A HREF="https://c.example/">라</A></DL></DL>
            """)
        #expect(quoted.map(\.folder).suffix(2) == [["일"], []] && quoted.last?.title == "라")
        #expect(BookmarkImport.html("<A HREF=\"https://a.example/>가</A>\n<A HREF='https://b.example/'>나</A>").last?.title == "나", "따옴표가 닫히지 않아도 읽는다")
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
        browser.toggleSidebar()
        browser.toggleBookmarks()
        browser.toggleSidebar()
        #expect(!browser.showsBookmarks && browser.sidebarShown, "접어 둔 탭 목록도 한 번에 나온다")

        browser.askName = { _, _ in "일" }
        browser.newBookmarkFolder(with: (url("a"), "가"))
        await eventually("새 폴더에 넣음") { bookmarks[url("a")]?.folder == ["일"] }
        #expect(browser.drop([url("a"), url("b")], into: []) && bookmarks.items.map(\.title) == ["b.example", "가"])
        #expect(bookmarks.items.allSatisfy { $0.folder.isEmpty })
        #expect(!browser.drop([URL(string: "javascript:alert(1)")!], into: ["일"]))
        browser.drop([url("b")], into: ["일"])
        browser.confirm = { _, _, _ in false }
        bookmarks.addFolder("집")
        browser.move(["집"], to: ["일"])
        browser.removeAll(in: ["일"])
        try await Task.sleep(for: .milliseconds(100))
        #expect(bookmarks.items.count == 2 && bookmarks.folders == [["일"], ["집"]], "묻고 지우거나 합친다")
        browser.confirm = { _, _, _ in true }
        browser.move(["집"], to: ["일"])
        await eventually("합침") { bookmarks.folders == [["일"]] }
        browser.removeAll(in: ["일"])
        await eventually("지움") { bookmarks.items.map(\.title) == ["가"] && bookmarks.folders.isEmpty }
    }
}
