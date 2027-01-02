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
