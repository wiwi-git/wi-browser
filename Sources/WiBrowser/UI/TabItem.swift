import SwiftUI

/// 탭 줄의 탭 하나.
struct TabItem: View {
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
        HStack(spacing: 6) {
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
        .padding(.horizontal, 8).frame(height: 28)
        // 맥의 선택 색은 창이 앞에 없으면 회색이 되어 다른 탭과 구별되지 않는다.
        .background(tab === store.selected ? AnyShapeStyle(.tint.opacity(0.4)) : tab === store.beside ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.quaternary.opacity(0.4)), in: .rect(cornerRadius: 7))
        .background(Color.accentColor.opacity(flashes ? 0.7 : 0), in: .rect(cornerRadius: 7))
        // 새로 열린 탭은 잠깐 밝혔다가 서서히 되돌린다.
        .task(id: store.justOpened?.id) {
            // 움직임을 줄였으면 번쩍이지 않는다. 안 본 탭의 점과 아래 알림은 그대로 보인다.
            guard store.justOpened === tab, !reduceMotion else { return }
            flashes = true
            try? await Task.sleep(for: .seconds(0.3))
            withAnimation(.easeOut(duration: 1.2)) { flashes = false }
        }
        .background(TabGrip(tab: tab))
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
                Button("옆에 나란히 보기") { browser.showBeside(tab) }
            }
            if tab.rules.belongsToUser {
                Divider()
                Button(tab.isPinned ? "고정 풀기" : "탭 고정") { store.pin(tab, !tab.isPinned) }
                Menu("묶음에 넣기") {
                    ForEach(store.groups.filter { $0 !== tab.group }) { group in Button(group.name) { store.move(tab, to: group) } }
                    Button("새 묶음…") { Task { await browser.newGroup(with: tab) } }
                }
                if tab.group != nil { Button("묶음에서 빼기") { store.move(tab, to: nil) } }
                if store.tabs.count > 1 { Button("새 창으로 옮기기") { browser.openInNewWindow(tab) } }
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
        .accessibilityActions {
            // 끌지 못해도 차례를 바꿀 수 있게 한다.
            if tab.rules.belongsToUser {
                Button("왼쪽으로 옮기기") { shift(-1) }
                Button("오른쪽으로 옮기기") { shift(1) }
            }
        }
        .accessibilityAddTraits(tab === store.selected ? [.isButton, .isSelected] : .isButton)
    }

    private func shift(_ steps: Int) { Announcer.say(store.move(tab, by: steps) ? "탭을 옮겼습니다" : "더 옮길 수 없습니다") }
}
