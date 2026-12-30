import AppKit
import SwiftUI

/// 아직 아무것도 열지 않은 탭. 빈 웹페이지는 늘 하얘서, 시스템 테마를 따르는 화면으로 덮는다.
struct NewTabPage: View {
    let browser: BrowserWindow
    let tab: Tab
    @State private var text = ""
    @State private var suggestions = AddressSuggestions()
    @FocusState private var focused: Bool
    private var store: TabStore { browser.store }

    var body: some View {
        Group {
            if let owner = tab.owner {
                // AI가 쓸 탭이다. 여기에 글을 쓰면 AI의 작업과 섞인다.
                Label("\(owner.label)이(가) 연 새 탭입니다", systemImage: "sparkles").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { area in
                    ScrollView {
                        VStack(spacing: 0) {
                            DefaultBrowserHint(browser: browser)
                            Spacer(minLength: 24)
                            search.zIndex(1)
                            Spacer(minLength: 32)
                            bookmarks
                        }
                        .padding(.horizontal, 32).padding(.bottom, 28)
                        .frame(maxWidth: .infinity, minHeight: area.size.height)
                    }
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        // 시스템 설정에서 바꾸고 돌아올 수도 있다.
        .onAppear { browser.defaultBrowser.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in browser.defaultBrowser.refresh() }
        .task {
            // 앞의 새 탭 화면이 사라지면서 커서를 거둬 가므로, 그 뒤에 가져온다.
            try? await Task.sleep(for: .milliseconds(50))
            // 나눠 볼 때 옆 화면이 커서를 가져가지 않는다.
            if !Task.isCancelled, tab === store.selected { focused = true }
        }
    }

    private var search: some View {
        VStack(spacing: 22) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 84, height: 84).accessibilityHidden(true)
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("\(store.preferences.values.search.name) 검색 또는 주소 입력", text: $text)
                    .textFieldStyle(.plain).font(.title3).focused($focused).accessibilityLabel("\(store.preferences.values.search.name) 검색 또는 주소")
                    .onSubmit { open(suggestions.choice?.url.absoluteString ?? text) }
                    .onKeyPress(.downArrow) { suggestions.move(1) ? .handled : .ignored }
                    .onKeyPress(.upArrow) { suggestions.move(-1) ? .handled : .ignored }
                    .onExitCommand { suggestions.items.isEmpty ? text = "" : suggestions.hide() }
            }
            .padding(.horizontal, 18).frame(height: 48)
            .background(Color(nsColor: .controlBackgroundColor), in: .capsule)
            .overlay { Capsule().strokeBorder(focused ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator), lineWidth: focused ? 2 : 1) }
            .overlay(alignment: .top) { SuggestionList(suggestions: suggestions, open: open).padding(.top, 54) }
            if tab.profile == .ai {
                Label("AI 프로필 탭입니다. 로그인과 쿠키를 내 탭과 나눕니다.", systemImage: "sparkles").font(.callout).foregroundStyle(.purple)
            }
        }
        .frame(maxWidth: 580)
        .onChange(of: suggestions.chosen) { suggestions.announce() }
        .onChange(of: text) { suggestions.show(Suggestion.find(text, history: store.history, bookmarks: store.bookmarks, uses: store.preferences.values)) }
    }

    @ViewBuilder private var bookmarks: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("북마크").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                if !store.bookmarks.items.isEmpty { Button("모두 보기") { browser.showsBookmarks = true }.buttonStyle(.link) }
            }
            if store.bookmarks.items.isEmpty {
                Text("페이지에서 주소창의 별을 누르면(⌘D) 여기에 나옵니다.").foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 10)], spacing: 10) {
                    ForEach(store.bookmarks.items.prefix(12)) { item in
                        BookmarkTile(item: item) { open(item.url.absoluteString) }
                            .contextMenu {
                                Button("새 탭에서 열기") { store.open(item.url, select: false) }
                                Button("북마크 빼기") { store.bookmarks.remove(item.url) }
                            }
                    }
                }
            }
        }.frame(maxWidth: 760)
    }

    private func open(_ address: String) {
        suggestions.hide()
        store.select(tab)
        browser.go(address)
    }
}

private struct BookmarkTile: View {
    let item: Bookmarks.Bookmark
    let open: () -> Void
    @State private var hovering = false
    private var host: String { (item.url.host() ?? "").replacing(/^www\./, with: "") }

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Text(host.prefix(1).uppercased()).font(.headline).foregroundStyle(.white)
                    .frame(width: 30, height: 30).background(color, in: .rect(cornerRadius: 7)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title.isEmpty ? host : item.title).lineLimit(1)
                    Text(host).accessibilityHidden(item.title.isEmpty).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(9)
            .background(.primary.opacity(hovering ? 0.1 : 0.05), in: .rect(cornerRadius: 10))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .hint(item.title.isEmpty ? item.url.absoluteString : "\(item.title)\n\(item.url.absoluteString)")
    }

    /// 같은 사이트는 늘 같은 색이다. `hashValue`는 켤 때마다 바뀐다.
    private var color: Color {
        Color(hue: Double(host.unicodeScalars.reduce(0) { ($0 * 31 + Int($1.value)) % 360 }) / 360, saturation: 0.55, brightness: 0.62)
    }
}

/// 탭이 새로 열렸다고 잠깐 알린다. 뒤에 열린 탭은 바로 볼 수 있게 한다.
struct NewTabNotice: View {
    let store: TabStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let tab = store.justOpened {
                HStack(spacing: 10) {
                    Image(systemName: "plus.square.on.square").foregroundStyle(.tint).accessibilityHidden(true)
                    if tab === store.selected {
                        Text("새 탭을 열었습니다")
                    } else {
                        Text("뒤에 새 탭을 열었습니다: \(tab.label)").lineLimit(1).truncationMode(.middle)
                        Button("보기") {
                            store.dismissNotice()
                            store.select(tab)
                        }.buttonStyle(.link)
                    }
                }
                .padding(.horizontal, 16).frame(height: 36).frame(maxWidth: 420).fixedSize()
                .background(Color(nsColor: .windowBackgroundColor), in: .capsule)
                .overlay { Capsule().strokeBorder(.separator) }
                .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                .padding(.bottom, 18)
                // 누를 것이 없을 때는 아래의 북마크를 막지 않는다.
                .allowsHitTesting(tab !== store.selected)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: store.justOpened?.id)
        .task(id: store.justOpened?.id) {
            guard let tab = store.justOpened else { return }
            Announcer.say(tab === store.selected ? "새 탭을 열었습니다" : "뒤에 새 탭을 열었습니다: \(tab.label)")
            try? await Task.sleep(for: .seconds(tab === store.selected ? 1.8 : 4))
            if !Task.isCancelled { store.dismissNotice() }
        }
    }
}
