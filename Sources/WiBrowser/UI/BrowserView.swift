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
                Divider()
                WebArea(view: browser.store.container)
                    .overlay {
                        if let tab = browser.store.selected, tab.page.isUnsafe {
                            UnsafePage(page: tab.page).id(tab.id)
                        } else if let tab = browser.store.selected, let error = tab.loadError {
                            ErrorPage(browser: browser, tab: tab, message: error).id(tab.id)
                        } else if let tab = browser.store.selected, tab.isBlank {
                            NewTabPage(browser: browser, tab: tab).id(tab.id)
                        }
                    }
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
                TranslatorPanel(browser: browser).frame(width: 410)
            }
            if browser.activityShown {
                Divider()
                ActivityPanel(browser: browser).frame(width: 270)
            }
        }
        .overlay { HintLayer(hints: browser.hints) }
        .environment(browser.hints)
        .onChange(of: browser.captionedFullscreen?.id) { browser.placeCaptions() }
        .ignoresSafeArea()
        .sheet(isPresented: $browser.showsConnections) {
            ConnectionsView(connections: browser.connections) { browser.showsConnections = false }
        }
        .sheet(isPresented: $browser.showsActivityHistory) {
            ActivityHistoryView(log: browser.agents.log) { browser.showsActivityHistory = false }
        }
        .sheet(isPresented: $browser.showsExtensions) { ExtensionsView(browser: browser) }
        .sheet(item: $browser.library) { LibraryView(browser: browser, section: $0) }
    }
}

/// 웹뷰를 담는 뷰는 탭 저장소나 번역기가 갖고 있고, 화면을 다시 그려도 바뀌지 않는다.
struct WebArea: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ view: NSView, context: Context) {}
}
