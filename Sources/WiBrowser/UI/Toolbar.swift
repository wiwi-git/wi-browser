import SwiftUI

struct Toolbar: View {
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
            if browser.agents.sessions.contains(where: { $0.connected && !$0.isPaused }) {
                icon("pause.circle", "AI 모두 멈춤 (⌘.)") { browser.pauseAll() }
            }
            icon("sidebar.right", "AI 활동") { browser.toggleActivity() }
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

struct FindBar: View {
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
