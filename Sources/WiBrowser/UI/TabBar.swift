import SwiftUI

/// 도구 막대 아래의 탭 줄. 내 탭 다음에 AI의 탭이 연결별로 묶여 놓인다.
struct TabBar: View {
    let browser: BrowserWindow
    static let height = 38.0
    /// 탭이 많으면 이만큼까지 좁히고, 더 많으면 옆으로 넘긴다.
    private static let tabWidths = 110.0...210.0
    @State private var width = 1000.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var store: TabStore { browser.store }

    /// AI의 탭은 연결별로 묶는다.
    private var aiGroups: [(id: Int, session: Session, tabs: [Tab])] {
        Dictionary(grouping: store.tabs.filter { $0.owner != nil }) { $0.owner!.id }
            .sorted { $0.key < $1.key }.map { (id: $0.key, session: $0.value[0].owner!, tabs: $0.value) }
    }

    var body: some View {
        let groups = store.groups.filter { !store.tabs(in: $0).isEmpty }, aiGroups = aiGroups
        let count = store.pinned.count + store.loose.count + groups.reduce(0) { $0 + store.shownTabs(in: $1).count } + aiGroups.reduce(0) { $0 + $1.tabs.count }
        let tabWidth = Self.tabWidth(count: count, groups: groups.count + aiGroups.count, in: width)
        HStack(spacing: 8) {
            ScrollViewReader { list in
                ScrollView(.horizontal) {
                    HStack(spacing: 4) {
                        HStack(spacing: 4) {
                            tabs(store.pinned, tabWidth)
                            if !store.pinned.isEmpty { Divider().frame(height: 18) }
                            ForEach(groups) { group in
                                HStack(spacing: 4) {
                                    GroupHeader(group: group, browser: browser)
                                    tabs(store.shownTabs(in: group), tabWidth)
                                }.background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 7))
                            }
                            tabs(store.loose, tabWidth)
                        }.accessibilityElement(children: .contain).accessibilityLabel("내 탭")
                        ForEach(aiGroups, id: \.id) { group in
                            HStack(spacing: 4) {
                                AIHeader(session: group.session, browser: browser)
                                tabs(group.tabs, tabWidth)
                            }.background(group.session.color.opacity(0.12), in: .rect(cornerRadius: 7))
                        }
                    }.padding(.leading, 8).frame(maxHeight: .infinity).background(WheelArea())
                }
                .scrollIndicators(.never)
                .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
                .onChange(of: store.selected?.id, initial: true) { _, id in show(id, in: list) }
                // 창을 좁혀도 보고 있는 탭이 줄 밖으로 나가지 않게 한다.
                .onChange(of: width) { if let id = store.selected?.id { list.scrollTo("탭 \(id)") } }
                .onChange(of: store.justOpened?.id) { _, id in show(id, in: list) }
            }
            IconButton("plus", "새 탭 (⌘T)") { browser.newTab() }
            IconButton("magnifyingglass", "열린 탭 찾기 (⇧⌘F)") { browser.findTab() }
        }
        .padding(.trailing, 12)
        .frame(height: Self.height)
        .accessibilityElement(children: .contain).accessibilityLabel("탭 줄")
    }

    /// 묶음의 이름이 차지할 자리를 어림해 빼고 남은 너비를 나눈다.
    static func tabWidth(count: Int, groups: Int, in width: Double) -> Double {
        let each = (width - 20 - Double(groups) * 100) / Double(max(count, 1)) - 4
        return min(max(each, tabWidths.lowerBound), tabWidths.upperBound)
    }

    private func tabs(_ tabs: [Tab], _ width: Double) -> some View {
        ForEach(tabs) { TabItem(tab: $0, browser: browser).frame(width: width).id("탭 \($0.id)") }
    }

    private func show(_ id: Tab.ID?, in list: ScrollViewProxy) {
        if let id { withAnimation(reduceMotion ? nil : .default) { list.scrollTo("탭 \(id)") } }
    }
}

/// AI의 이름과 그 탭을 모두 닫는 버튼.
private struct AIHeader: View {
    let session: Session
    let browser: BrowserWindow

    var body: some View {
        HStack(spacing: 4) {
            Text(session.label).font(.caption.bold()).foregroundStyle(session.color).lineLimit(1).accessibilityAddTraits(.isHeader)
            Button("\(session.label)의 탭 모두 닫기", systemImage: "xmark") { browser.agents.closeAll(of: session) }
                .labelStyle(.iconOnly).buttonStyle(.borderless).controlSize(.small)
                .hint("이 AI의 탭 모두 닫기 (내가 넘긴 탭은 되찾음)")
        }.padding(.leading, 8).fixedSize()
    }
}

/// 탭 묶음의 이름. 누르면 접고 편다.
private struct GroupHeader: View {
    let group: TabGroup
    let browser: BrowserWindow
    private var store: TabStore { browser.store }

    var body: some View {
        Button { store.collapse(group, !group.isCollapsed) } label: {
            HStack(spacing: 5) {
                Image(systemName: group.isCollapsed ? "folder.fill" : "folder").foregroundStyle(.tint)
                Text(group.name).fontWeight(.medium).lineLimit(1).truncationMode(.tail).frame(maxWidth: 140)
                if group.isCollapsed { Text("\(store.tabs(in: group).count)").font(.caption).foregroundStyle(.secondary) }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary).rotationEffect(.degrees(group.isCollapsed ? 0 : 180))
            }
            .padding(.horizontal, 8).frame(height: 28).fixedSize().contentShape(.rect)
        }
        .buttonStyle(.plain)
        .hint(group.isCollapsed ? "\(group.name) 펴기" : "\(group.name) 접기")
        .accessibilityLabel("탭 묶음 \(group.name)")
        .accessibilityValue("탭 \(store.tabs(in: group).count)개, \(group.isCollapsed ? "접힘" : "펼침")")
        .contextMenu {
            Button("이름 바꾸기…") { Task { await browser.rename(group) } }
            Button("묶음 풀기") { store.ungroup(group) }
            Button("묶음의 탭 모두 닫기") { store.close(store.tabs(in: group)) }
        }
    }
}

private struct TabItem: View {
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

/// 세로로만 도는 휠로도 탭 줄을 넘긴다. 맥은 가로 스크롤에 ⇧를 누르게 한다.
private struct WheelArea: NSViewRepresentable {
    func makeNSView(context: Context) -> WheelView { WheelView() }
    func updateNSView(_ view: WheelView, context: Context) {}
}

final class WheelView: NSView {
    private var monitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, event.window === window, event.scrollingDeltaX == 0, event.scrollingDeltaY != 0 else { return event }
            return scroll(at: event.locationInWindow, by: event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 30)) ? nil : event
        }
    }

    /// 탭 줄 위에서 돌린 것이 아니면 아무것도 하지 않고 false를 준다.
    func scroll(at place: NSPoint, by step: Double) -> Bool {
        guard let list = enclosingScrollView, let content = list.documentView, list.bounds.contains(list.convert(place, from: nil)) else { return false }
        let clip = list.contentView, last = max(content.frame.width - clip.bounds.width, 0)
        clip.scroll(to: NSPoint(x: min(max(clip.bounds.minX - step, 0), last), y: clip.bounds.minY))
        list.reflectScrolledClipView(clip)
        return true
    }
}
