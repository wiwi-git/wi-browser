import SwiftUI

/// 방문 기록을 찾고, 열고, 지운다.
struct HistoryView: View {
    let browser: BrowserWindow
    @State private var query = ""
    @State private var confirmsClear = false
    @FocusState private var searching: Bool
    private var store: TabStore { browser.store }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("방문 기록").font(.title2.bold())
                Spacer()
                TextField("제목이나 주소로 찾기", text: $query).textFieldStyle(.roundedBorder).frame(width: 240).focused($searching)
            }
            list
            HStack {
                Button("기록 모두 지우기…", role: .destructive) { confirmsClear = true }.disabled(store.history.visits.isEmpty)
                Spacer()
                Button("닫기") { browser.showsHistory = false }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20).frame(width: 640, height: 520)
        .onAppear { searching = true }
        .confirmationDialog("방문 기록을 모두 지울까요?", isPresented: $confirmsClear) {
            Button("모두 지우기", role: .destructive) { store.clearHistory() }
            Button("취소", role: .cancel) {}
        } message: {
            Text("되돌릴 수 없습니다. 사이트마다 기억한 확대 배율과 닫은 탭 목록도 지웁니다. 북마크와 로그인 상태는 그대로 둡니다.")
        }
    }

    @ViewBuilder private var list: some View {
        let visits = store.history.visits.filter { $0.matches(query) }
        if visits.isEmpty {
            Text(query.isEmpty ? "방문 기록이 없습니다." : "찾는 페이지가 없습니다.")
                .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(visits, id: \.url) { visit in
                        HStack(spacing: 10) {
                            Button { browser.openFromLibrary(visit.url) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(visit.title.isEmpty ? visit.url.host() ?? "" : visit.title).lineLimit(1)
                                    Text(visit.url.absoluteString).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                            }.buttonStyle(.plain)
                            Text(visit.last, format: .dateTime.month().day().hour().minute()).font(.caption).foregroundStyle(.tertiary)
                            Button("지우기", systemImage: "xmark") { store.forget(visit.url) }.labelStyle(.iconOnly).buttonStyle(.borderless).help("지우기")
                        }.padding(.horizontal, 6).padding(.vertical, 6)
                    }
                }
            }
        }
    }
}
