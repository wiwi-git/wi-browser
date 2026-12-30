import SwiftUI
import UniformTypeIdentifiers

/// 방문 기록과 북마크를 찾고, 열고, 지운다.
struct LibraryView: View {
    enum Section: String, CaseIterable, Identifiable {
        case history = "방문 기록", bookmarks = "북마크"
        var id: Self { self }
    }
    private struct Row: Identifiable {
        let id: URL
        let title: String
        let date: Date?
    }

    let browser: BrowserWindow
    @State var section: Section
    @State private var query = ""
    @State private var confirmsClear = false
    /// 가져오기를 눌렀을 때 찾은 브라우저.
    @State private var sources: [BookmarkImport.Source] = []
    @State private var picksSource = false
    @State private var picksFile = false
    @State private var importResult: String?
    @FocusState private var searching: Bool
    private var store: TabStore { browser.store }

    private var rows: [Row] {
        switch section {
        case .history: store.history.visits.filter { $0.matches(query) }.map { Row(id: $0.url, title: $0.title, date: $0.last) }
        case .bookmarks: store.bookmarks.items.filter { $0.matches(query) }.map { Row(id: $0.url, title: $0.title, date: nil) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("", selection: $section) { ForEach(Section.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                TextField("제목이나 주소로 찾기", text: $query).textFieldStyle(.roundedBorder).frame(width: 240).focused($searching)
            }
            list
            HStack {
                if section == .history {
                    Button("기록 모두 지우기…", role: .destructive) { confirmsClear = true }.disabled(store.history.visits.isEmpty)
                }
                if section == .bookmarks {
                    Button("가져오기…") {
                        sources = BookmarkImport.sources()
                        picksSource = true
                    }
                    if let importResult { Text(importResult).font(.callout).foregroundStyle(.secondary) }
                }
                Spacer()
                Button("닫기") { browser.library = nil }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20).frame(width: 640, height: 520)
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
        .confirmationDialog("방문 기록을 모두 지울까요?", isPresented: $confirmsClear) {
            Button("모두 지우기", role: .destructive) { store.clearHistory() }
            Button("취소", role: .cancel) {}
        } message: {
            Text("되돌릴 수 없습니다. 사이트마다 기억한 확대 배율과 닫은 탭 목록도 지웁니다. 북마크와 로그인 상태는 그대로 둡니다.")
        }
    }

    private func take(_ files: [URL]) {
        importResult = "읽는 중…"
        Task {
            let result = if let found = try? await BookmarkImport.read(files) {
                if found.isEmpty { "북마크를 찾지 못했습니다." } else {
                    switch store.bookmarks.add(found) {
                    case nil: "저장하지 못했습니다. 디스크의 남은 공간을 확인하세요."
                    case .init(): "모두 이미 있는 북마크입니다."
                    case let added?: "\(added.new)개를 가져오고, 이미 있던 \(added.filed)개를 폴더에 정리했습니다."
                    }
                }
            } else { "파일을 읽지 못했습니다." }
            importResult = result
            Announcer.say(result)
        }
    }

    @ViewBuilder private var list: some View {
        let rows = rows
        if rows.isEmpty {
            Text(!query.isEmpty ? "찾는 페이지가 없습니다." : section == .history ? "방문 기록이 없습니다." : "북마크가 없습니다. 주소창의 별을 누르거나, 아래에서 다른 브라우저의 것을 가져오세요.")
                .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView { LazyVStack(spacing: 0) { ForEach(rows) { row($0) } } }
        }
    }

    private func row(_ row: Row) -> some View {
        HStack(spacing: 10) {
            Button { browser.openFromLibrary(row.id) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.title.isEmpty ? row.id.host() ?? "" : row.title).lineLimit(1)
                    Text(row.id.absoluteString).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
            }.buttonStyle(.plain)
            if let date = row.date {
                Text(date, format: .dateTime.month().day().hour().minute()).font(.caption).foregroundStyle(.tertiary)
            }
            Button("지우기", systemImage: "xmark") { remove(row.id) }.labelStyle(.iconOnly).buttonStyle(.borderless).help("지우기")
        }.padding(.horizontal, 6).padding(.vertical, 6)
    }

    private func remove(_ url: URL) {
        switch section {
        case .history: store.forget(url)
        case .bookmarks: store.bookmarks.remove(url)
        }
    }
}
