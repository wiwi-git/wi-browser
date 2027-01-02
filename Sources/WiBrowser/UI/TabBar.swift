import SwiftUI

/// 도구 막대 아래의 탭 줄. 내 탭 다음에 AI의 탭이 연결별로 묶여 놓인다.
struct TabBar: View {
    let browser: BrowserWindow
    static let height = 38.0
    /// 탭이 많으면 이만큼까지 좁히고, 더 많으면 옆으로 넘긴다.
    private static let tabWidths = 110.0...210.0
    private static let spacing = 4.0
    @State private var width = 1000.0
    /// 옆으로 넘긴 만큼.
    @State private var scrolled = 0.0
    @State private var drag: TabDrag?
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
                        HStack(spacing: Self.spacing) {
                            tabs(store.pinned, tabWidth)
                            if !store.pinned.isEmpty { Divider().frame(height: 18) }
                            ForEach(groups) { group in
                                HStack(spacing: Self.spacing) {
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
                    }.padding(.leading, 8).frame(maxHeight: .infinity).background(StripInput { track($0, tabWidth + Self.spacing) })
                }
                .scrollIndicators(.never)
                .onScrollGeometryChange(for: Double.self) { $0.contentOffset.x } action: { scrolled = $1 }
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
        ForEach(tabs) { tab in
            TabItem(tab: tab, browser: browser).frame(width: width).id("탭 \(tab.id)")
                .offset(x: offset(of: tab, in: tabs, width + Self.spacing))
                // 끄는 탭은 마우스를 바로 따라가고, 비켜 주는 탭만 미끄러진다.
                .animation(reduceMotion || drag == nil || drag?.tab === tab ? nil : .snappy(duration: 0.2), value: steps(in: tabs, width + Self.spacing))
                .opacity(drag?.tab === tab && drag?.isOutside == true ? 0.35 : 1)
                .zIndex(drag?.tab === tab ? 1 : 0)
        }
    }

    // MARK: 끌어서 차례 바꾸기

    private func track(_ step: TabDragStep, _ each: Double) {
        switch step {
        case .began(let tab):
            // 여기서 고르면 접은 묶음의 탭이 사라져 끄는 탭이 마우스에서 밀려난다. 놓을 때 고른다.
            drag = TabDrag(tab: tab, scrolled: scrolled)
        case .moved(let distance, let place):
            guard let tab = drag?.tab else { return }
            let info = browser.dropInfo(at: place)
            drag?.moved = distance
            drag?.isOutside = info != nil
            if let info { browser.tabGhost.follow(place, tab, info) } else { browser.tabGhost.hide() }
        case .cancelled:
            browser.tabGhost.hide()
            drag = nil
        case .ended(let place):
            browser.tabGhost.hide()
            guard let tab = drag?.tab else { return }
            if browser.dropInfo(at: place) != nil {
                drag = nil
                _ = browser.drop(tab, at: place)
                return
            }
            let steps = steps(in: store.row(of: tab), each)
            // 놓는 순간 밀어 둔 만큼과 새 차례가 맞바뀐다. 움직이면 탭이 튀어 보인다.
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                drag = nil
                let hasMoved = store.move(tab, by: steps)
                store.select(tab)
                if hasMoved { Announcer.say("탭을 옮겼습니다") }
            }
        }
    }

    /// 끄는 탭이 지금 몇 칸 옮겨 갔는지. 다른 줄의 탭을 끌고 있으면 0이다.
    private func steps(in tabs: [Tab], _ each: Double) -> Int {
        guard let drag, !drag.isOutside, let index = tabs.firstIndex(where: { $0 === drag.tab }) else { return 0 }
        return Self.steps(moved: drag.distance(scrolled), index: index, count: tabs.count, each: each)
    }
    /// `moved`만큼 끌면 몇 칸을 가는지. 고정한 탭과 묶음은 자기 자리 안에서만 움직인다.
    static func steps(moved: Double, index: Int, count: Int, each: Double) -> Int {
        min(max(Int((moved / each).rounded()), -index), count - 1 - index)
    }

    private func offset(of tab: Tab, in tabs: [Tab], _ each: Double) -> Double {
        guard let drag, !drag.isOutside, let from = tabs.firstIndex(where: { $0 === drag.tab }), let index = tabs.firstIndex(where: { $0 === tab }) else { return 0 }
        if index == from { return min(max(drag.distance(scrolled), -Double(from) * each), Double(tabs.count - 1 - from) * each) }
        let to = from + steps(in: tabs, each)
        if from < index, index <= to { return -each }
        return to <= index && index < from ? each : 0
    }

    private func show(_ id: Tab.ID?, in list: ScrollViewProxy) {
        if let id { withAnimation(reduceMotion ? nil : .default) { list.scrollTo("탭 \(id)") } }
    }
}

/// 끌고 있는 탭.
private struct TabDrag {
    let tab: Tab
    /// 끌기 시작할 때 탭 줄이 넘어가 있던 만큼. 끄는 동안 휠로 넘겨도 마우스를 따라가게 한다.
    let scrolled: Double
    var moved = 0.0
    var isOutside = false
    func distance(_ now: Double) -> Double { moved + now - scrolled }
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

enum TabDragStep {
    case began(Tab)
    /// 누른 곳에서 옆으로 움직인 거리와, 화면에서의 자리.
    case moved(Double, NSPoint)
    case ended(NSPoint)
    /// 놓은 것을 알 수 없다. 메뉴가 뜨면 놓는 이벤트가 오지 않는다.
    case cancelled
}

/// 탭이 놓인 자리를 알려 준다. 누르기는 그대로 SwiftUI가 받는다.
private struct TabGrip: NSViewRepresentable {
    let tab: Tab
    func makeNSView(context: Context) -> TabGripView { TabGripView() }
    func updateNSView(_ view: TabGripView, context: Context) { view.tab = tab }
}

final class TabGripView: NSView {
    fileprivate(set) weak var tab: Tab?
}

/// 탭 줄의 휠과 탭 끌기. 이벤트를 창보다 먼저 보므로 창이 뒤에 있어도 바로 끌 수 있다.
private struct StripInput: NSViewRepresentable {
    let onDrag: (TabDragStep) -> Void
    func makeNSView(context: Context) -> StripInputView { StripInputView() }
    func updateNSView(_ view: StripInputView, context: Context) { view.onDrag = onDrag }
}

final class StripInputView: NSView {
    /// 이만큼 움직여야 끄는 것으로 본다. 누르다 손이 떨린 것은 누르기로 둔다.
    private static let slack = 6.0
    private var monitor: Any?
    fileprivate var onDrag: (TabDragStep) -> Void = { _ in }
    private var pressed: (tab: Tab, place: NSPoint)?
    private var isDragging = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor) }
        cancel()
        monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self, event.window === window else { return event }
            guard event.type == .scrollWheel else { return drag(event) }
            guard event.scrollingDeltaX == 0, event.scrollingDeltaY != 0 else { return event }
            return scroll(at: event.locationInWindow, by: event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 30)) ? nil : event
        }
    }

    private func cancel() {
        pressed = nil
        guard isDragging else { return }
        isDragging = false
        onDrag(.cancelled)
    }

    private func drag(_ event: NSEvent) -> NSEvent? {
        let place = event.locationInWindow
        switch event.type {
        case .leftMouseDown:
            // 아직 밀려난 채로 보이는 탭을 누른 것이라, 이번 누름은 제자리로 돌리는 데만 쓴다.
            if isDragging {
                cancel()
                return nil
            }
            // ⌃를 누른 클릭은 메뉴를 연다.
            pressed = event.modifierFlags.contains(.control) ? nil : tab(at: place).map { ($0, place) }
            return event
        case .leftMouseDragged:
            guard let pressed else { return event }
            if !isDragging {
                guard hypot(place.x - pressed.place.x, place.y - pressed.place.y) >= Self.slack else { return event }
                isDragging = true
                onDrag(.began(pressed.tab))
            }
            onDrag(.moved(place.x - pressed.place.x, event.window?.convertPoint(toScreen: place) ?? .zero))
            return nil
        default:
            defer { pressed = nil }
            guard isDragging else { return event }
            isDragging = false
            onDrag(.ended(event.window?.convertPoint(toScreen: place) ?? .zero))
            // 놓은 자리의 닫기 버튼이 눌리지 않게, 창 밖에서 놓은 것으로 전한다.
            return NSEvent.mouseEvent(
                with: .leftMouseUp, location: NSPoint(x: -10_000, y: -10_000), modifierFlags: event.modifierFlags, timestamp: event.timestamp,
                windowNumber: event.windowNumber, context: nil, eventNumber: event.eventNumber, clickCount: event.clickCount, pressure: 0)
        }
    }

    /// 끌 수 있는 탭. 시트가 떠 있거나 AI의 탭이면 없다.
    private func tab(at place: NSPoint) -> Tab? {
        guard window?.attachedSheet == nil, let list = enclosingScrollView, list.bounds.contains(list.convert(place, from: nil)), let content = list.documentView else { return nil }
        func grips(_ view: NSView) -> [TabGripView] { ((view as? TabGripView).map { [$0] } ?? []) + view.subviews.flatMap(grips) }
        let tab = grips(content).first { $0.bounds.contains($0.convert(place, from: nil)) }?.tab
        return tab?.rules.belongsToUser == true ? tab : nil
    }

    /// 세로로만 도는 휠로도 탭 줄을 넘긴다. 맥은 가로 스크롤에 ⇧를 누르게 한다. 탭 줄 위에서 돌린 것이 아니면 아무것도 하지 않고 false를 준다.
    func scroll(at place: NSPoint, by step: Double) -> Bool {
        guard let list = enclosingScrollView, let content = list.documentView, list.bounds.contains(list.convert(place, from: nil)) else { return false }
        let clip = list.contentView, last = max(content.frame.width - clip.bounds.width, 0)
        clip.scroll(to: NSPoint(x: min(max(clip.bounds.minX - step, 0), last), y: clip.bounds.minY))
        list.reflectScrolledClipView(clip)
        return true
    }
}
