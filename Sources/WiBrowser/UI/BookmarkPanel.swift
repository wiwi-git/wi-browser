import SwiftUI

/// 페이지 옆에 붙는 북마크 목록. 폴더로 정리하고, 찾고, 다른 브라우저에서 가져온다.
struct BookmarkPanel: View {
    let browser: BrowserWindow
    @State private var query = ""
    @State private var importResult: String?
    /// 가져오기를 눌렀을 때 찾은 브라우저.
    @State private var sources: [BookmarkImport.Source] = []
    @State private var picksSource = false
    @State private var picksFile = false
    @FocusState private var searching: Bool
    private var bookmarks: Bookmarks { browser.store.bookmarks }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("북마크").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                IconButton("folder.badge.plus", "새 폴더") {
                    // 찾는 동안에는 폴더가 보이지 않는다.
                    query = ""
                    browser.newBookmarkFolder()
                }
                IconButton("square.and.arrow.down", "다른 브라우저에서 가져오기") {
                    sources = BookmarkImport.sources()
                    picksSource = true
                }
                IconButton("xmark", "북마크 닫기 (⌥⌘B)") { browser.toggleBookmarks() }
            }.padding(.leading, 14).padding(.trailing, 10).frame(height: 44)
            TextField("북마크 찾기", text: $query).textFieldStyle(.roundedBorder).focused($searching).padding(.horizontal, 10).padding(.bottom, 8)
                .onExitCommand { if query.isEmpty { browser.showsBookmarks = false } else { query = "" } }
                .onChange(of: searching) { browser.searchesBookmarks = searching }
            if let importResult {
                HStack(alignment: .top) {
                    Text(importResult).font(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    IconButton("xmark", "안내 닫기") { self.importResult = nil }
                }.padding(.horizontal, 12).padding(.bottom, 8)
            }
            BookmarkList(browser: browser, query: query)
        }
        // 탭 목록 없이 맨 왼쪽에 놓이면 창 버튼 자리를 비운다.
        .padding(.top, browser.sidebarShown ? 0 : 28)
        .overlay(alignment: .top) { if !browser.sidebarShown { TitleArea().frame(height: 28) } }
        .background(.regularMaterial)
        .onAppear { searching = true }
        .confirmationDialog("어디에서 북마크를 가져올까요?", isPresented: $picksSource) {
            ForEach(sources) { source in Button(source.name) { take(source.files) } }
            Button("내보낸 HTML 파일…") { picksFile = true }
            Button("취소", role: .cancel) {}
        } message: {
            Text("이 맥에서 쓴 적이 있는 브라우저만 나옵니다. Safari는 그 앱에서 북마크를 HTML 파일로 내보낸 뒤 고르세요. 폴더도 그대로 가져옵니다.")
        }
        .fileImporter(isPresented: $picksFile, allowedContentTypes: [.html]) { result in
            if case .success(let file) = result { take([file]) }
        }
    }

    private func take(_ files: [URL]) {
        importResult = "읽는 중…"
        Task {
            let result = if let found = try? await BookmarkImport.read(files) {
                if found.isEmpty { "북마크를 찾지 못했습니다." } else if let added = bookmarks.add(found) {
                    added.summary
                } else { "저장하지 못했습니다. 디스크의 남은 공간을 확인하세요." }
            } else { "파일을 읽지 못했습니다." }
            importResult = result
            Announcer.say(result)
        }
    }
}

/// 창의 너비를 읽지 않게 따로 둔다. 읽으면 창 크기를 바꿀 때마다 다시 찾는다.
private struct BookmarkList: View {
    let browser: BrowserWindow
    let query: String
    /// 끌어 온 것을 폴더 밖에 놓으려 한다.
    @State private var isTargeted = false

    var body: some View {
        let rows = browser.store.bookmarks.rows(matching: query)
        Group {
            if rows.isEmpty {
                Text(query.isEmpty ? "북마크가 없습니다. 주소창의 별을 누르거나(⌘D) 위의 버튼으로 가져오세요." : "찾는 북마크가 없습니다.")
                    .font(.callout).foregroundStyle(.secondary).padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(rows) { row in
                            switch row {
                            case .folder(let folder, let count): FolderRow(browser: browser, folder: folder, count: count)
                            case .page(let page, let depth): PageRow(browser: browser, page: page, depth: depth, isFound: !query.isEmpty)
                            }
                        }
                    }.padding(.horizontal, 6).padding(.bottom, 24)
                }
            }
        }
        .contentShape(.rect)
        .background(Color.accentColor.opacity(isTargeted && query.isEmpty ? 0.12 : 0))
        // 빈 곳에 놓으면 폴더에서 꺼낸다. 찾은 결과에서는 어디에 놓는지 보이지 않으므로 옮기지 않는다.
        .dropDestination(for: URL.self) { urls, _ in query.isEmpty && browser.drop(urls, into: []) } isTargeted: { isTargeted = $0 }
    }
}

private struct FolderRow: View {
    let browser: BrowserWindow
    let folder: Bookmarks.Folder
    let count: Int
    @State private var isTargeted = false
    private var bookmarks: Bookmarks { browser.store.bookmarks }
    private var isOpen: Bool { bookmarks.opened.contains(folder) }
    private var name: String { folder.last ?? "" }

    var body: some View {
        Button { bookmarks.open(folder, !isOpen) } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary).rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: 10)
                Image(systemName: "folder").foregroundStyle(.tint).frame(width: 16)
                Text(name).lineLimit(1)
                Spacer(minLength: 0)
            }.bookmarkRow(depth: folder.count - 1)
        }
        .buttonStyle(.plain)
        .background(Color.accentColor.opacity(isTargeted ? 0.35 : 0), in: .rect(cornerRadius: 6))
        .dropDestination(for: URL.self) { urls, _ in browser.drop(urls, into: folder) } isTargeted: { isTargeted = $0 }
        .hint(name)
        .accessibilityLabel("폴더 \(name)").accessibilityValue("\(count)개, \(isOpen ? "펼침" : "접힘")")
        .contextMenu {
            Button("이 안에 새 폴더…") { browser.newBookmarkFolder(in: folder) }
            Button("이름 바꾸기…") { browser.rename(folder) }
            Menu("폴더 옮기기") {
                if folder.count > 1 { Button("맨 위로") { move(into: []) } }
                ForEach(bookmarks.folders.filter { !$0.starts(with: folder) && $0 != Array(folder.dropLast()) }, id: \.self) { target in
                    Button(target.joined(separator: " / ")) { move(into: target) }
                }
            }
            Divider()
            Button("폴더만 없애기") { browser.report(bookmarks.dissolve(folder)) }
            Button("폴더와 북마크 지우기…", role: .destructive) { browser.removeAll(in: folder) }
        }
    }

    private func move(into parent: Bookmarks.Folder) {
        browser.move(folder, to: parent + [name])
    }
}

private struct PageRow: View {
    let browser: BrowserWindow
    let page: Bookmarks.Bookmark
    let depth: Int
    /// 찾은 결과면 어느 폴더의 것인지 보인다.
    let isFound: Bool
    @State private var isTargeted = false
    private var name: String { page.name }
    private func remove() { browser.report(browser.store.bookmarks.remove(page.url)) }
    private func openInNewTab() { browser.store.open(page.url, select: false) }
    private func open() {
        if NSApp.currentEvent?.modifierFlags.contains(.command) == true { openInNewTab() } else { browser.openFromLibrary(page.url) }
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "globe").foregroundStyle(.secondary).frame(width: 16)
            VStack(alignment: .leading, spacing: 0) {
                Text(name).lineLimit(1)
                if isFound, !page.folder.isEmpty { Text(page.folder.joined(separator: " / ")).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 0)
            if let keyword = page.keyword { Text(keyword).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
        }
        // 폴더의 화살표만큼 들인다.
        .padding(.leading, 16).bookmarkRow(depth: depth)
        // 버튼으로 만들면 끌 수 없다.
        .onTapGesture(perform: open)
        .draggable(page.url)
        // 같은 폴더의 줄에 놓은 것이다. 받지 않으면 목록이 받아 폴더에서 꺼낸다.
        .background(Color.accentColor.opacity(isTargeted && !isFound ? 0.2 : 0), in: .rect(cornerRadius: 6))
        .dropDestination(for: URL.self) { urls, _ in !isFound && browser.drop(urls, into: page.folder) } isTargeted: { isTargeted = $0 }
        .focusable(interactions: .activate)
        .onKeyPress(.return) { open(); return .handled }
        .onKeyPress(.space) { open(); return .handled }
        .onKeyPress(.delete) { remove(); return .handled }
        .hint("\(name)\n\(page.url.absoluteString)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name).accessibilityValue([page.folder.isEmpty ? nil : "폴더 \(page.folder.joined(separator: ", "))", page.keyword.map { "키워드 \($0)" }].compactMap(\.self).joined(separator: ", "))
        .accessibilityAction { browser.openFromLibrary(page.url) }
        .accessibilityAction(named: "새 탭에서 열기", openInNewTab)
        .accessibilityAction(named: "이름 바꾸기") { browser.rename(page) }
        .accessibilityAction(named: "키워드 정하기") { browser.setKeyword(page) }
        .accessibilityActions {
            if page.keyword != nil { Button("키워드 빼기") { browser.report(browser.store.bookmarks.setKeyword(page.url, nil)) } }
        }
        .accessibilityAction(named: "북마크 지우기", remove)
        .accessibilityAddTraits(.isButton)
        // 하나로 묶은 뒤에 달아야 VoiceOver의 메뉴 열기가 남는다.
        .contextMenu {
            Button("새 탭에서 열기", action: openInNewTab)
            Divider()
            Button("이름 바꾸기…") { browser.rename(page) }
            Button(page.keyword == nil ? "키워드 정하기…" : "키워드 바꾸기…") { browser.setKeyword(page) }
            if page.keyword != nil { Button("키워드 빼기") { browser.report(browser.store.bookmarks.setKeyword(page.url, nil)) } }
            FolderMenu(browser: browser, url: page.url, title: page.title)
            Divider()
            Button("북마크 지우기", role: .destructive, action: remove)
        }
    }
}

/// 페이지를 넣을 폴더를 고른다. 북마크가 아니면 넣으면서 북마크로 만든다.
struct FolderMenu: View {
    let browser: BrowserWindow
    let url: URL
    let title: String

    var body: some View {
        let bookmarks = browser.store.bookmarks, current = bookmarks[url]?.folder
        Menu("폴더에 넣기") {
            ForEach(bookmarks.folders.filter { $0 != current }, id: \.self) { folder in
                Button(folder.joined(separator: " / ")) { put(in: folder) }
            }
            Divider()
            if current?.isEmpty == false { Button("폴더에서 빼기") { put(in: []) } }
            Button("새 폴더…") { browser.newBookmarkFolder(with: (url, title)) }
        }
    }
    private func put(in folder: Bookmarks.Folder) { browser.report(browser.store.bookmarks.put(url, title: title, in: folder)) }
}

private extension View {
    func bookmarkRow(depth: Int) -> some View {
        // 아주 깊은 폴더도 이름이 보이게 들이는 폭을 묶는다.
        padding(.leading, 6 + Double(min(depth, 6)) * 14).padding(.trailing, 6).frame(maxWidth: .infinity, minHeight: 28, alignment: .leading).contentShape(.rect)
    }
}

extension Bookmarks.Added {
    /// 가져온 결과를 알리는 말.
    var summary: String {
        let done = [
            new > 0 ? "\(new)개를 가져왔습니다." : nil,
            filed > 0 ? "이미 있던 \(filed)개를 폴더에 정리했습니다." : nil,
            keyed > 0 ? "이미 있던 \(keyed)개에 키워드를 채웠습니다." : nil,
        ].compactMap(\.self)
        let refusal = refused > 0 ? ["키워드 \(refused)개는 이미 쓰는 것이거나 쓸 수 없는 말이어서 가져오지 않았습니다."] : []
        return ((done.isEmpty ? ["모두 이미 있는 북마크입니다."] : done) + refusal).joined(separator: " ")
    }
}

extension BrowserWindow {
    /// 저장하지 못했으면 알린다.
    @discardableResult
    func report(_ isSaved: Bool) -> Bool {
        if !isSaved { notice = Notice("북마크를 저장하지 못했습니다. 디스크의 남은 공간을 확인하세요.") }
        return isSaved
    }

    func newBookmarkFolder(in parent: Bookmarks.Folder = [], with page: (url: URL, title: String)? = nil) {
        Task {
            guard let name = await askName("새 북마크 폴더의 이름", "") else { return }
            let folder = store.bookmarks.addFolder(name, in: parent)
            guard report(folder != nil), let folder, let page else { return }
            report(store.bookmarks.put(page.url, title: page.title, in: folder))
        }
    }
    func rename(_ folder: Bookmarks.Folder) {
        Task { if let name = await askName("북마크 폴더의 이름", folder.last ?? "") { move(folder, to: folder.dropLast() + [name]) } }
    }
    /// 그 이름의 폴더가 이미 있으면 묻고 합친다.
    func move(_ folder: Bookmarks.Folder, to new: Bookmarks.Folder) {
        Task {
            if new != folder, store.bookmarks.folders.contains(new) {
                guard await confirm("‘\(new.last ?? "")’ 폴더가 이미 있습니다. 합칠까요?", "두 폴더의 북마크가 한 폴더에 섞입니다. 되돌릴 수 없습니다.", "합치기") else { return }
            }
            if report(store.bookmarks.move(folder, to: new)), new.count > 1 { store.bookmarks.open(Array(new.dropLast())) }
        }
    }
    func rename(_ page: Bookmarks.Bookmark) {
        Task { if let title = await askName("북마크의 이름", page.title) { report(store.bookmarks.rename(page.url, title)) } }
    }
    func setKeyword(_ page: Bookmarks.Bookmark) {
        Task {
            guard let text = await askKeyword("주소창에 치면 ‘\(page.name)’(으)로 바로 갈 키워드", page.keyword ?? "") else { return }
            guard !text.isEmpty else { return _ = report(store.bookmarks.setKeyword(page.url, nil)) }
            guard let keyword = Bookmarks.keyword(from: text) else { return notice = Notice("키워드는 띄어쓰기와 . / : ? # % 없이 50자까지 쓸 수 있습니다. localhost는 주소로 읽혀 쓸 수 없습니다.") }
            if let other = store.bookmarks.items.first(where: { $0.keyword == keyword && $0.url != page.url }) {
                guard await confirm("‘\(keyword)’은(는) ‘\(other.name)’의 키워드입니다. 옮길까요?", "이제 ‘\(keyword)’을(를) 치면 ‘\(page.name)’(으)로 갑니다.", "옮기기") else { return }
            }
            if report(store.bookmarks.setKeyword(page.url, keyword)) { notice = Notice("주소창에 ‘\(keyword)’을(를) 치고 Enter를 누르면 바로 갑니다.") }
        }
    }
    func removeAll(in folder: Bookmarks.Folder) {
        Task {
            let count = store.bookmarks.count(in: folder)
            guard await confirm("‘\(folder.last ?? "")’ 폴더를 지울까요?", "안에 든 북마크 \(count)개도 함께 지웁니다. 되돌릴 수 없습니다.", "지우기") else { return }
            report(store.bookmarks.removeAll(in: folder))
        }
    }

    /// 끌어다 놓은 북마크를 옮긴다. 페이지에서 끌어 온 링크면 새로 넣는다.
    @discardableResult
    func drop(_ urls: [URL], into folder: Bookmarks.Folder) -> Bool {
        let urls = urls.filter { $0.recordable != nil }
        return !urls.isEmpty && urls.allSatisfy { report(store.bookmarks.put($0, title: $0.host() ?? "", in: folder)) }
    }
}
