import SwiftUI

struct Toolbar: View {
    let browser: BrowserWindow
    let tab: Tab?
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            icon("sidebar.left", "사이드바 (⇧⌘S)") { browser.toggleSidebar() }
            icon("chevron.left", "뒤로 (⌘[)", isEnabled: tab?.canGoBack == true) { browser.back() }
            icon("chevron.right", "앞으로 (⌘])", isEnabled: tab?.canGoForward == true) { browser.forward() }
            if tab?.isLoading == true {
                icon("xmark", "불러오기 중지") { browser.stop() }
            } else {
                icon("arrow.clockwise", "새로고침 (⌘R)") { browser.reload() }
            }
            HStack(spacing: 6) {
                if tab?.profile == .ai {
                    Label("AI 프로필", systemImage: "sparkles").font(.caption).foregroundStyle(.purple)
                }
                if tab?.shownURL?.isUnencrypted == true {
                    Label("주의: 암호화 안 됨", systemImage: "lock.open.fill").font(.caption).foregroundStyle(.orange).fixedSize()
                        .hint(Self.unencrypted).accessibilityHint(Self.unencrypted)
                }
                TextField("검색 또는 주소 입력", text: $text)
                    .accessibilityLabel("주소와 검색")
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit { browser.go(browser.suggestions.choice?.url.absoluteString ?? text) }
                    .onKeyPress(.downArrow) { browser.suggestions.move(1) ? .handled : .ignored }
                    .onKeyPress(.upArrow) { browser.suggestions.move(-1) ? .handled : .ignored }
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
            icon(
                isBookmarked ? "star.fill" : "star", isBookmarked ? "북마크 빼기 (⌘D)" : "북마크 넣기 (⌘D)", isEnabled: tab?.url?.recordable != nil
            ) { browser.toggleBookmark() }
            ExtensionsMenu(browser: browser)
            if browser.agents.sessions.contains(where: { $0.connected && !$0.isPaused }) {
                icon("pause.circle", "AI 모두 멈춤 (⌘.)") { browser.pauseAll() }
            }
            icon("textformat.size", tab?.readerURL == nil ? "본문 크게 보기 (⇧⌘B)" : "원래 페이지로 (⇧⌘B)", isEnabled: tab?.isBlank == false) { browser.toggleReader() }
            icon("speaker.wave.2", "본문 소리로 읽기 (⇧⌘R)", isEnabled: tab?.isBlank == false) { browser.readAloud() }
            icon("translate", "구글 번역 (⇧⌘L)") { browser.toggleTranslator() }
            icon("sidebar.right", "AI 활동 (⇧⌘A)") { browser.toggleActivity() }
        }
        // 사이드바를 접으면 창 버튼 자리를 비운다.
        .padding(.leading, browser.showsSidebar ? 12 : 84)
        .padding(.trailing, 12)
        .frame(height: 44)
        .onChange(of: tab?.id, initial: true) { text = tab?.shownURL?.absoluteString ?? "" }
        .onChange(of: tab?.shownURL) { if !focused { text = tab?.shownURL?.absoluteString ?? "" } }
        .onChange(of: browser.addressFocus) { focused = true }
        .onChange(of: focused) { if !focused { text = tab?.shownURL?.absoluteString ?? "" } }
        .onChange(of: browser.suggestions.chosen) { browser.suggestions.announce() }
        .onChange(of: text) { suggest() }
        .onChange(of: focused) { suggest() }
    }

    private static let unencrypted = "주고받는 내용을 중간에서 엿보거나 바꿀 수 있습니다. 비밀번호나 카드 정보를 입력하지 마세요."
    private var isBookmarked: Bool { browser.store.bookmarks.contains(tab?.url) }

    /// 사용자가 쓴 글에만 제안한다. 앱이 채운 주소에는 띄우지 않는다.
    private func suggest() {
        guard focused, text != tab?.shownURL?.absoluteString else { return browser.suggestions.hide() }
        browser.suggestions.show(Suggestion.find(text, history: browser.store.history, bookmarks: browser.store.bookmarks))
    }

    private func icon(_ name: String, _ label: String, isEnabled: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: name).frame(width: 20, height: 20) }
            .buttonStyle(.borderless).accessibilityLabel(label.withoutKeys)
            // 누를 수 없을 때도 힌트가 뜨도록 힌트를 바깥에 둔다.
            .disabled(!isEnabled).hint(label)
    }
}

struct FindBar: View {
    @Bindable var browser: BrowserWindow
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            TextField("페이지에서 찾기", text: $browser.findText)
                .accessibilityLabel("페이지에서 찾기")
                .textFieldStyle(.roundedBorder).frame(width: 260)
                .focused($focused)
                .onSubmit { browser.findNext() }
                .onExitCommand { browser.closeFind() }
            Button("이전", systemImage: "chevron.up") { browser.findPrevious() }.hint("이전 찾기 (⇧⌘G)")
            Button("다음", systemImage: "chevron.down") { browser.findNext() }.hint("다음 찾기 (⌘G)")
            if browser.findMissed { Text("찾는 글이 없습니다").foregroundStyle(.secondary) }
            Spacer()
            Button("닫기", systemImage: "xmark") { browser.closeFind() }.hint("찾기 닫기 (esc)")
        }
        .labelStyle(.iconOnly).buttonStyle(.borderless)
        .padding(.horizontal, 12).padding(.bottom, 8)
        .onChange(of: browser.findFocus, initial: true) { focused = true }
        .onChange(of: browser.findText) { browser.findMissed = false }
        .onChange(of: browser.findMissed) { if browser.findMissed { Announcer.say("찾는 글이 없습니다") } }
    }
}
