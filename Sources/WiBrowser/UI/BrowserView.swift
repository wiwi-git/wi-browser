import SwiftUI

struct BrowserView: View {
    @Bindable var browser: BrowserWindow

    var body: some View {
        VStack(spacing: 0) {
            Toolbar(browser: browser, tab: browser.store.selected)
            if browser.showsTabBar { TabBar(browser: browser) }
            Divider()
            HStack(spacing: 0) {
                if browser.showsBookmarks {
                    BookmarkPanel(browser: browser).frame(width: BrowserWindow.bookmarksWidth)
                    Divider()
                }
                VStack(spacing: 0) {
                    if browser.find.isShown {
                        FindBar(find: browser.find)
                        Divider()
                    }
                    WebArea(view: browser.store.container)
                        .overlay { PaneCovers(browser: browser) }
                        .overlay(alignment: .bottom) {
                            VStack(spacing: 0) {
                                NewTabNotice(store: browser.store)
                                if !browser.captionsFloat { CaptionBar(captions: browser.store.captions) }
                                ReaderBar(browser: browser)
                                DescriptionCard(browser: browser)
                                ReadAloudBar(browser: browser)
                                if let notice = browser.notice { NoticeBar(notice: notice) { browser.notice = nil } }
                            }
                        }
                        .overlay(alignment: .top) { RequestBars(browser: browser) }
                        .overlay(alignment: .top) { SuggestionList(suggestions: browser.suggestions, open: browser.go).padding(.horizontal, 40).padding(.top, 4) }
                }
                if browser.translatorShown {
                    Divider()
                    TranslatorPanel(browser: browser).frame(width: BrowserWindow.translatorWidth)
                }
                if browser.activityShown {
                    Divider()
                    ActivityPanel(browser: browser).frame(width: BrowserWindow.activityWidth)
                }
            }
        }
        .overlay { HintLayer(hints: browser.hints) }
        .environment(browser.hints)
        .onChange(of: browser.captionedFullscreen?.id) { browser.placeCaptions() }
        .ignoresSafeArea()
        .sheet(isPresented: $browser.showsSettings, onDismiss: browser.didLeaveSettings) { SettingsView(browser: browser) }
        .sheet(isPresented: $browser.showsActivityHistory) {
            ActivityHistoryView(log: browser.agents.log) { browser.showsActivityHistory = false }
        }
        .sheet(isPresented: $browser.showsTabFinder) { TabFinder(browser: browser) }
        .sheet(isPresented: $browser.showsHistory) { HistoryView(browser: browser) }
    }
}

/// 보이는 탭마다, 웹페이지 대신 보일 화면을 덮는다.
private struct PaneCovers: View {
    let browser: BrowserWindow

    var body: some View {
        let store = browser.store, panes = store.panes
        GeometryReader { area in
            let frames = PaneContainer.frames(count: panes.count, ratio: store.splitRatio, in: area.size)
            ForEach(Array(zip(panes, frames)), id: \.0.id) { tab, frame in
                cover(tab)
                    // 덮은 화면을 누르면 그쪽을 고른다. 웹페이지를 누른 것은 `BrowserWindow`가 본다.
                    .simultaneousGesture(TapGesture().onEnded { if tab === store.beside { store.select(tab) } }, isEnabled: tab.isCovered)
                    .frame(width: frame.width, height: frame.height)
                    // 어느 쪽에 주소창과 단축키가 쓰이는지 보인다.
                    .overlay(alignment: .top) {
                        if panes.count == 2, tab === store.selected {
                            Rectangle().fill(.tint).frame(height: 3).allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .offset(x: frame.minX)
            }
        }
    }

    @ViewBuilder private func cover(_ tab: Tab) -> some View {
        if tab.page.isUnsafe {
            UnsafePage(page: tab.page, isSelected: tab === browser.store.selected).id(tab.id)
        } else if let error = tab.loadError {
            ErrorPage(browser: browser, tab: tab, message: error).id(tab.id)
        } else if tab.isBlank {
            NewTabPage(browser: browser, tab: tab).id(tab.id)
        } else {
            Color.clear.allowsHitTesting(false)
        }
    }
}

/// 웹뷰를 담는 뷰는 탭 저장소나 번역기가 갖고 있고, 화면을 다시 그려도 바뀌지 않는다.
struct WebArea: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ view: NSView, context: Context) {}
    /// 늘 주어진 만큼만 쓴다. 맡겨 두면 나눈 안쪽 화면의 너비에 맞추느라, 창을 좁혔을 때 화면이 창 밖으로 나간다.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? { proposal.replacingUnspecifiedDimensions(by: .zero) }
}
