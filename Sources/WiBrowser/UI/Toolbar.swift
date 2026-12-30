import SwiftUI

struct Toolbar: View {
    let browser: BrowserWindow
    let tab: Tab?
    @State private var text = ""
    @State private var width = 1000.0
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            IconButton("sidebar.left", "사이드바 (⇧⌘S)") { browser.toggleSidebar() }
            IconButton("chevron.left", "뒤로 (⌘[)", isEnabled: tab?.canGoBack == true) { browser.back() }
            IconButton("chevron.right", "앞으로 (⌘])", isEnabled: tab?.canGoForward == true) { browser.forward() }
            // 버튼을 바꿔 끼우면 키보드와 VoiceOver가 있던 자리를 잃는다.
            IconButton(tab?.isLoading == true ? "xmark" : "arrow.clockwise", tab?.isLoading == true ? "불러오기 중지" : "새로고침 (⌘R)") {
                if tab?.isLoading == true { browser.stop() } else { browser.reload() }
            }
            HStack(spacing: 6) {
                if let tab, tab.isGiven, let owner = tab.owner {
                    Label("\(owner.label)에게 넘긴 탭", systemImage: "arrowshape.turn.up.right.fill")
                        .labelStyle(Shortened(isShort: isNarrow)).font(.caption).foregroundStyle(owner.color).fixedSize()
                    Button("되찾기") { browser.takeBack(tab) }.controlSize(.small).hint("AI에게 넘긴 탭 되찾기")
                }
                if tab?.profile == .ai {
                    Label("AI 프로필", systemImage: "sparkles").labelStyle(Shortened(isShort: isNarrow)).font(.caption).foregroundStyle(.purple)
                }
                if tab?.shownURL?.isUnencrypted == true {
                    Label("주의: 암호화 안 됨", systemImage: "lock.open.fill").labelStyle(Shortened(isShort: isTight)).font(.caption).foregroundStyle(.orange).fixedSize()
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
            if !isTight {
                bookmark
                ExtensionsMenu(browser: browser)
            }
            if let tab, browser.agents.canGive(tab), !browser.receivers.isEmpty {
                Menu { GiveButtons(browser: browser, tab: tab) } label: {
                    Image(systemName: "arrowshape.turn.up.right").frame(width: 20, height: 20)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .hint("이 탭을 AI에게 넘기기").accessibilityLabel("이 탭을 AI에게 넘기기")
            }
            if browser.agents.sessions.contains(where: { $0.connected && !$0.isPaused }) {
                IconButton("pause.circle", "AI 모두 멈춤 (⌘.)") { browser.pauseAll() }
            }
            if isNarrow {
                Menu {
                    if isTight { bookmark }
                    tools
                    if isTight { Button("확장 프로그램…") { browser.openExtensions() } }
                } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 20, height: 20)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .hint("더 보기").accessibilityLabel("더 보기")
            } else {
                tools
            }
            IconButton("sidebar.right", "AI 활동 (⇧⌘A)") { browser.toggleActivity() }
        }
        // 사이드바를 접으면 창 버튼 자리를 비운다.
        .padding(.leading, browser.showsSidebar ? 12 : 84)
        .padding(.trailing, 12)
        .frame(height: 44)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
        .background { TitleArea() }
        .onChange(of: tab?.id, initial: true) { text = tab?.shownURL?.absoluteString ?? "" }
        .onChange(of: tab?.shownURL) { if !focused { text = tab?.shownURL?.absoluteString ?? "" } }
        .onChange(of: browser.addressFocus) { focused = true }
        .onChange(of: focused) { if !focused { text = tab?.shownURL?.absoluteString ?? "" } }
        .onChange(of: browser.suggestions.chosen) { browser.suggestions.announce() }
        .onChange(of: text) { suggest() }
        .onChange(of: focused) { suggest() }
    }

    /// 좁으면 주소창이 사라지지 않게 덜 쓰는 버튼을 메뉴로 옮긴다.
    private var isNarrow: Bool { width < 760 }
    private var isTight: Bool { width < 520 }

    private var bookmark: some View {
        ToolButton(
            isBookmarked ? "star.fill" : "star", isBookmarked ? "북마크 빼기 (⌘D)" : "북마크 넣기 (⌘D)", inMenu: isTight, isEnabled: tab?.url?.recordable != nil
        ) { browser.toggleBookmark() }
    }

    @ViewBuilder private var tools: some View {
        let store = browser.store, hasPage = tab?.isBlank == false
        ToolButton("rectangle.split.2x1", store.beside == nil ? "화면 나누기 (⌘\\)" : "화면 나누기 끝내기 (⌘\\)", inMenu: isNarrow) { browser.toggleSplit() }
        ToolButton("textformat.size", tab?.readerURL == nil ? "본문 크게 보기 (⇧⌘B)" : "원래 페이지로 (⇧⌘B)", inMenu: isNarrow, isEnabled: hasPage) { browser.toggleReader() }
        ToolButton("speaker.wave.2", readingLabel, inMenu: isNarrow, isEnabled: hasPage) { browser.readAloud() }
        ToolButton("text.below.photo", "AI가 화면 설명 (⇧⌘D)", inMenu: isNarrow, isEnabled: hasPage) { browser.describeScreen() }
        ToolButton("captions.bubble", store.captions.state == .off ? "실시간 자막 (⇧⌘K)" : "실시간 자막 끄기 (⇧⌘K)", inMenu: isNarrow) { browser.toggleCaptions() }
        // 늘 두면 버튼이 너무 많다. 소리가 나는 탭이나 작은 창이 떠 있을 때만 보인다.
        if tab?.isPlayingSound == true && tab?.rules.belongsToUser == true || store.floatingVideo.tab != nil {
            ToolButton("pip.enter", store.floatingVideo.tab == nil ? "영상 작은 창 (⇧⌘I)" : "작은 창 닫기 (⇧⌘I)", inMenu: isNarrow) { browser.toggleFloatingVideo() }
        }
        ToolButton("translate", "구글 번역 (⇧⌘L)", inMenu: isNarrow) { browser.toggleTranslator() }
    }

    private static let unencrypted = "주고받는 내용을 중간에서 엿보거나 바꿀 수 있습니다. 비밀번호나 카드 정보를 입력하지 마세요."
    private var readingLabel: String {
        let readAloud = browser.store.readAloud
        guard readAloud.isOn(tab) else { return "본문 소리로 읽기 (⇧⌘R)" }
        return readAloud.state == .paused ? "이어 읽기 (⇧⌘R)" : "읽기 멈춤 (⇧⌘R)"
    }
    private var isBookmarked: Bool { browser.store.bookmarks.contains(tab?.url) }

    /// 사용자가 쓴 글에만 제안한다. 앱이 채운 주소에는 띄우지 않는다.
    private func suggest() {
        guard focused, text != tab?.shownURL?.absoluteString else { return browser.suggestions.hide() }
        browser.suggestions.show(Suggestion.find(text, history: browser.store.history, bookmarks: browser.store.bookmarks))
    }
}

/// 도구 막대에서는 그림만, 메뉴 안에서는 이름까지 보인다.
private struct ToolButton: View {
    let icon: String
    let label: String
    let inMenu: Bool
    let isEnabled: Bool
    let action: () -> Void

    init(_ icon: String, _ label: String, inMenu: Bool, isEnabled: Bool = true, _ action: @escaping () -> Void) {
        (self.icon, self.label, self.inMenu, self.isEnabled, self.action) = (icon, label, inMenu, isEnabled, action)
    }

    var body: some View {
        if inMenu {
            Button(label, systemImage: icon, action: action).disabled(!isEnabled)
        } else {
            IconButton(icon, label, isEnabled: isEnabled, action)
        }
    }
}

/// 좁으면 그림만 보인다. VoiceOver는 그대로 읽는다.
private struct Shortened: LabelStyle {
    let isShort: Bool
    func makeBody(configuration: Configuration) -> some View {
        if isShort {
            configuration.icon.accessibilityLabel { _ in configuration.title }
        } else {
            HStack(spacing: 4) {
                configuration.icon
                configuration.title
            }
        }
    }
}

/// 탭을 넘길 AI를 고른다.
struct GiveButtons: View {
    let browser: BrowserWindow
    let tab: Tab
    var body: some View {
        ForEach(browser.receivers) { session in
            Button("\(session.label)에게 넘기기…") { Task { await browser.give(tab, to: session) } }
        }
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
    }
}
