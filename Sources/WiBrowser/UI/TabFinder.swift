import SwiftUI

/// 열린 탭을 제목이나 주소로 찾아 옮겨 간다.
struct TabFinder: View {
    let browser: BrowserWindow
    @State private var query = ""
    @State private var chosen = 0
    @FocusState private var focused: Bool

    var body: some View {
        let found = browser.store.find(query)
        VStack(alignment: .leading, spacing: 12) {
            TextField("열린 탭 찾기", text: $query).textFieldStyle(.roundedBorder).font(.title3).focused($focused)
                .onSubmit { if found.indices.contains(chosen) { open(found[chosen]) } }
                .onKeyPress(.downArrow) { move(1, in: found) }
                .onKeyPress(.upArrow) { move(-1, in: found) }
            if found.isEmpty {
                Text("찾는 탭이 없습니다.").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { list in
                    ScrollView {
                        LazyVStack(spacing: 2) { ForEach(Array(found.enumerated()), id: \.element.id) { row($1, isChosen: $0 == chosen) } }
                    }
                    .onChange(of: chosen) { if found.indices.contains(chosen) { list.scrollTo(found[chosen].id) } }
                }
            }
            HStack {
                Text("탭 \(found.count)개").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("닫기") { browser.showsTabFinder = false }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20).frame(width: 560, height: 420)
        .onAppear { focused = true }
        .onChange(of: query) { chosen = 0 }
    }

    private func move(_ step: Int, in found: [Tab]) -> KeyPress.Result {
        guard found.indices.contains(chosen + step) else { return .handled }
        chosen += step
        Announcer.say(found[chosen].label)
        return .handled
    }

    private func row(_ tab: Tab, isChosen: Bool) -> some View {
        Button { open(tab) } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(tab.label).lineLimit(1)
                    if let place = tab.owner?.label ?? tab.group?.name ?? (tab.isPinned ? "고정" : tab.store !== browser.store ? "다른 창" : nil) {
                        Text(place).font(.caption).foregroundStyle(tab.owner?.color ?? .secondary)
                    }
                }
                Text(tab.shownURL?.absoluteString ?? "새 탭").font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            .padding(.horizontal, 10).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
            .background(isChosen ? AnyShapeStyle(.selection.opacity(0.35)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7)).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func open(_ tab: Tab) {
        browser.showsTabFinder = false
        browser.store.show(tab)
    }
}
