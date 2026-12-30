import SwiftUI

struct Sidebar: View {
    let browser: BrowserWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var store: TabStore { browser.store }

    /// AI의 탭은 연결별로 묶는다.
    private var aiGroups: [(id: Int, session: Session, tabs: [Tab])] {
        Dictionary(grouping: store.tabs.filter { $0.owner != nil }) { $0.owner!.id }
            .sorted { $0.key < $1.key }.map { (id: $0.key, session: $0.value[0].owner!, tabs: $0.value) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollViewReader { list in ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    header("내 탭") {
                        Button("열린 탭 찾기", systemImage: "magnifyingglass") { browser.findTab() }.hint("열린 탭 찾기 (⇧⌘F)")
                        Button("새 탭", systemImage: "plus") { browser.newTab() }.hint("새 탭 (⌘T)")
                    }
                    rows(store.pinned)
                    if !store.pinned.isEmpty { Divider().padding(.horizontal, 8).padding(.vertical, 3) }
                    ForEach(store.groups.filter { !store.tabs(in: $0).isEmpty }) { group in
                        GroupHeader(group: group, browser: browser)
                        rows(store.tabs(in: group).filter { !group.isCollapsed || $0 === store.selected }).padding(.leading, 14)
                    }
                    rows(store.loose)
                    ForEach(aiGroups, id: \.id) { group in
                        header(group.session.label) {
                            Button("모두 닫기", systemImage: "xmark") {
                                // 내가 보던 탭은 닫지 않고 되찾는다.
                                for tab in group.tabs { if tab.isGiven { browser.takeBack(tab) } else { store.close(tab) } }
                            }.hint("이 AI의 탭 모두 닫기")
                        }.padding(.top, 10)
                        rows(group.tabs)
                    }
                }.padding(8)
            }
            .onChange(of: store.justOpened?.id) { _, id in if let id { withAnimation(reduceMotion ? nil : .default) { list.scrollTo("탭 \(id)") } } }
            }
            if !store.downloads.items.isEmpty { DownloadList(downloads: store.downloads) }
        }
        .padding(.top, 36)
        .overlay(alignment: .top) { TitleArea().frame(height: 36) }
        .background(.regularMaterial)
    }

    private func rows(_ tabs: [Tab]) -> some View {
        ForEach(tabs) { TabRow(tab: $0, browser: browser).id("탭 \($0.id)") }
    }

    private func header(_ title: String, @ViewBuilder action: () -> some View) -> some View {
        HStack {
            Text(title).font(.caption.bold()).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
            Spacer()
            action().labelStyle(.iconOnly).buttonStyle(.borderless)
        }.padding(.horizontal, 8).frame(height: 24)
    }
}

/// 탭 묶음의 이름. 누르면 접고 편다.
private struct GroupHeader: View {
    let group: TabGroup
    let browser: BrowserWindow
    private var store: TabStore { browser.store }

    var body: some View {
        Button { store.collapse(group, !group.isCollapsed) } label: {
            HStack(spacing: 8) {
                Image(systemName: group.isCollapsed ? "folder.fill" : "folder").foregroundStyle(.tint).frame(width: 16)
                Text(group.name).fontWeight(.medium).lineLimit(1)
                Spacer(minLength: 0)
                if group.isCollapsed { Text("\(store.tabs(in: group).count)").font(.caption).foregroundStyle(.secondary) }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary).rotationEffect(.degrees(group.isCollapsed ? 0 : 90))
            }
            .padding(.horizontal, 8).frame(height: 30).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hint(group.isCollapsed ? "\(group.name) 펴기" : "\(group.name) 접기")
        .accessibilityLabel("탭 묶음 \(group.name)")
        .accessibilityValue("탭 \(store.tabs(in: group).count)개, \(group.isCollapsed ? "접힘" : "펼침")")
        .contextMenu {
            Button("이름 바꾸기…") { Task { await browser.rename(group) } }
            Button("묶음 풀기") { store.ungroup(group) }
            Button("묶음의 탭 모두 닫기") { store.tabs(in: group).forEach(store.close) }
        }
    }
}

private struct TabRow: View {
    let tab: Tab
    let browser: BrowserWindow
    private var store: TabStore { browser.store }
    @State private var hovering = false
    @State private var flashes = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 그림으로만 보이는 것을 말로 옮긴다.
    private var status: String {
        [
            tab.owner.map { tab.isGiven ? "\($0.label)에게 넘긴 탭" : "\($0.label)의 탭" } ?? (tab.profile == .ai ? "AI 프로필" : nil), tab.isLoading ? "불러오는 중" : nil,
            tab.loadError != nil ? "열지 못함" : nil, tab.isUnseen ? "아직 보지 않음" : nil,
            tab.isPlayingSound ? "소리 나는 중" : nil, tab === store.beside ? "옆에 보임" : nil,
            tab.isPinned ? "고정됨" : nil,
        ].compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if tab.isLoading {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: tab.loadError != nil ? "exclamationmark.triangle" : tab.isGiven ? "arrowshape.turn.up.right.fill" : tab.profile == .ai ? "sparkles" : "globe")
                        .foregroundStyle(tab.profile == .ai || tab.isGiven ? AnyShapeStyle(tab.owner?.color ?? .purple) : AnyShapeStyle(.secondary))
                }
            }.frame(width: 16)
            Text(tab.label).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            // 소리를 듣지 못하면 어느 탭에서 소리가 나는지 알 수 없다.
            if tab.isPlayingSound { Image(systemName: "speaker.wave.2.fill").font(.caption).foregroundStyle(.tint) }
            if tab.isPinned {
                Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary)
            } else if hovering {
                Button("탭 닫기", systemImage: "xmark") { store.close(tab) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).controlSize(.small).hint("탭 닫기")
            } else if tab.isUnseen {
                Circle().fill(.tint).frame(width: 7, height: 7)
            }
        }
        .padding(.horizontal, 8).frame(height: 30)
        .background(tab === store.selected ? AnyShapeStyle(.selection.opacity(0.35)) : tab === store.beside ? AnyShapeStyle(.selection.opacity(0.15)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7))
        .background(Color.accentColor.opacity(flashes ? 0.7 : 0), in: .rect(cornerRadius: 7))
        // 새로 열린 탭은 잠깐 밝혔다가 서서히 되돌린다.
        .task(id: store.justOpened?.id) {
            // 움직임을 줄였으면 번쩍이지 않는다. 안 본 탭의 점과 아래 알림은 그대로 보인다.
            guard store.justOpened === tab, !reduceMotion else { return }
            flashes = true
            try? await Task.sleep(for: .seconds(0.3))
            withAnimation(.easeOut(duration: 1.2)) { flashes = false }
        }
        .contentShape(.rect)
        .onTapGesture { store.select(tab) }
        .onHover { hovering = $0 }
        .hint(tab.label)
        .contextMenu {
            if tab.isGiven { Button("AI에게서 되찾기") { browser.takeBack(tab) } }
            if browser.agents.canGive(tab) { GiveButtons(browser: browser, tab: tab) }
            if tab === store.beside {
                Button("화면 나누기 끝내기") { store.unsplit() }
            } else if tab !== store.selected {
                Button("옆에 나란히 보기") { store.split(with: tab, onLeft: tab.owner == nil && store.selected?.owner != nil) }
            }
            if tab.rules.belongsToUser {
                Divider()
                Button(tab.isPinned ? "고정 풀기" : "탭 고정") { store.pin(tab, !tab.isPinned) }
                Menu("묶음에 넣기") {
                    ForEach(store.groups.filter { $0 !== tab.group }) { group in Button(group.name) { store.move(tab, to: group) } }
                    Button("새 묶음…") { Task { await browser.newGroup(with: tab) } }
                }
                if tab.group != nil { Button("묶음에서 빼기") { store.move(tab, to: nil) } }
                Divider()
            }
            Button("탭 닫기") { store.close(tab) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tab.label)
        .accessibilityValue(status)
        // 하나로 묶은 뒤에 달아야 남는다.
        .accessibilityAction { store.select(tab) }
        .accessibilityAction(named: "탭 닫기") { store.close(tab) }
        .accessibilityAddTraits(tab === store.selected ? [.isButton, .isSelected] : .isButton)
    }
}

private struct DownloadList: View {
    let downloads: Downloads

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            HStack {
                Text("다운로드").font(.caption.bold()).foregroundStyle(.secondary)
                Spacer()
                Button("목록 비우기", systemImage: "xmark") { downloads.clearFinished() }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).hint("목록 비우기 (파일은 남음)")
            }
            ForEach(downloads.items.prefix(4)) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                    switch item.state {
                    case .running: ProgressView(value: item.progress).controlSize(.small)
                    case .done:
                        Button("Finder에서 보기") { NSWorkspace.shared.activateFileViewerSelecting([item.file]) }
                            .buttonStyle(.link).font(.caption)
                    case .failed(let reason): Text("실패: \(reason)").font(.caption).foregroundStyle(.red).lineLimit(2)
                    }
                }
            }
        }.padding(.horizontal, 14).padding(.bottom, 12)
    }
}
