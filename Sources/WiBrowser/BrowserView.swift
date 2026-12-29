import SwiftUI

struct BrowserView: View {
    @Bindable var browser: BrowserWindow

    var body: some View {
        HStack(spacing: 0) {
            if browser.showsSidebar {
                Sidebar(browser: browser).frame(width: 230)
                Divider()
            }
            VStack(spacing: 0) {
                Toolbar(browser: browser, tab: browser.store.selected)
                if browser.showsFind { FindBar(browser: browser) }
                if let error = browser.store.selected?.loadError { ErrorBar(browser: browser, message: error) }
                Divider()
                WebArea(view: browser.store.container)
            }
        }
        .ignoresSafeArea()
    }
}

/// 웹뷰를 담는 뷰는 탭 저장소가 갖고 있고, 화면을 다시 그려도 바뀌지 않는다.
private struct WebArea: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ view: NSView, context: Context) {}
}

private struct Toolbar: View {
    let browser: BrowserWindow
    let tab: Tab?
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            icon("sidebar.left", "사이드바") { browser.toggleSidebar() }
            icon("chevron.left", "뒤로") { browser.back() }.disabled(tab?.canGoBack != true)
            icon("chevron.right", "앞으로") { browser.forward() }.disabled(tab?.canGoForward != true)
            if tab?.isLoading == true {
                icon("xmark", "중지") { browser.stop() }
            } else {
                icon("arrow.clockwise", "새로고침") { browser.reload() }
            }
            HStack(spacing: 6) {
                if tab?.profile == .ai {
                    Label("AI 프로필", systemImage: "sparkles").font(.caption).foregroundStyle(.purple)
                } else if tab?.url?.scheme == "http" {
                    Image(systemName: "lock.open").foregroundStyle(.orange).help("암호화되지 않은 연결")
                }
                TextField("검색 또는 주소 입력", text: $text)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit { browser.go(text) }
                    .onExitCommand {
                        text = tab?.shownURL?.absoluteString ?? ""
                        focused = false
                    }
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 8))
            .overlay(alignment: .bottomLeading) {
                if let tab, tab.isLoading {
                    GeometryReader { area in
                        Capsule().fill(.tint).frame(width: area.size.width * tab.progress, height: 2)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }.padding(.horizontal, 6).allowsHitTesting(false)
                }
            }
        }
        // 사이드바를 접으면 창 버튼 자리를 비운다.
        .padding(.leading, browser.showsSidebar ? 12 : 84)
        .padding(.trailing, 12)
        .frame(height: 44)
        .onChange(of: tab?.id, initial: true) { text = tab?.shownURL?.absoluteString ?? "" }
        .onChange(of: tab?.shownURL) { if !focused { text = tab?.shownURL?.absoluteString ?? "" } }
        .onChange(of: browser.addressFocus) { focused = true }
        .onChange(of: focused) { if !focused { text = tab?.shownURL?.absoluteString ?? "" } }
    }

    private func icon(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).frame(width: 20, height: 20) }
            .buttonStyle(.borderless).help(label).accessibilityLabel(label)
    }
}

private struct FindBar: View {
    @Bindable var browser: BrowserWindow
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            TextField("페이지에서 찾기", text: $browser.findText)
                .textFieldStyle(.roundedBorder).frame(width: 260)
                .focused($focused)
                .onSubmit { browser.findNext() }
                .onExitCommand { browser.closeFind() }
            Button("이전", systemImage: "chevron.up") { browser.findPrevious() }
            Button("다음", systemImage: "chevron.down") { browser.findNext() }
            if browser.findMissed { Text("찾는 글이 없습니다").foregroundStyle(.secondary) }
            Spacer()
            Button("닫기", systemImage: "xmark") { browser.closeFind() }
        }
        .labelStyle(.iconOnly).buttonStyle(.borderless)
        .padding(.horizontal, 12).padding(.bottom, 8)
        .onChange(of: browser.findFocus, initial: true) { focused = true }
        .onChange(of: browser.findText) { browser.findMissed = false }
    }
}

private struct ErrorBar: View {
    let browser: BrowserWindow
    let message: String
    var body: some View {
        HStack {
            Label(message, systemImage: "exclamationmark.triangle").lineLimit(2)
            Spacer()
            Button("다시 시도") { browser.reload() }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.orange.opacity(0.18))
    }
}

private struct Sidebar: View {
    let browser: BrowserWindow
    private var store: TabStore { browser.store }

    /// AI의 탭은 연결별로 묶는다.
    private var aiGroups: [(id: Int, tabs: [Tab])] {
        Dictionary(grouping: store.tabs.filter { $0.owner != nil }) { $0.owner!.id }
            .sorted { $0.key < $1.key }.map { (id: $0.key, tabs: $0.value) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    header("내 탭") {
                        Button("새 탭", systemImage: "plus") { browser.newTab() }.help("새 탭 (⌘T)")
                    }
                    ForEach(store.tabs.filter { $0.owner == nil }) { TabRow(tab: $0, store: store) }
                    ForEach(aiGroups, id: \.id) { group in
                        header("AI \(group.id)") {
                            Button("모두 닫기", systemImage: "xmark") { group.tabs.forEach(store.close) }.help("이 AI의 탭 모두 닫기")
                        }.padding(.top, 10)
                        ForEach(group.tabs) { TabRow(tab: $0, store: store) }
                    }
                }.padding(8)
            }
            if !store.downloads.items.isEmpty { DownloadList(downloads: store.downloads) }
        }
        .padding(.top, 36)
        .background(.regularMaterial)
    }

    private func header(_ title: String, @ViewBuilder action: () -> some View) -> some View {
        HStack {
            Text(title).font(.caption.bold()).foregroundStyle(.secondary)
            Spacer()
            action().labelStyle(.iconOnly).buttonStyle(.borderless)
        }.padding(.horizontal, 8).frame(height: 24)
    }
}

private struct TabRow: View {
    let tab: Tab
    let store: TabStore
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if tab.isLoading {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: tab.loadError != nil ? "exclamationmark.triangle" : tab.profile == .ai ? "sparkles" : "globe")
                        .foregroundStyle(tab.profile == .ai ? AnyShapeStyle(.purple) : AnyShapeStyle(.secondary))
                }
            }.frame(width: 16)
            Text(tab.label).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
            if hovering {
                Button("탭 닫기", systemImage: "xmark") { store.close(tab) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).controlSize(.small)
            }
        }
        .padding(.horizontal, 8).frame(height: 30)
        .background(tab === store.selected ? AnyShapeStyle(.selection.opacity(0.35)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7))
        .contentShape(.rect)
        .onTapGesture { store.select(tab) }
        .onHover { hovering = $0 }
        .help(tab.label)
        .accessibilityElement(children: .combine)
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
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("목록 비우기 (파일은 남음)")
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
