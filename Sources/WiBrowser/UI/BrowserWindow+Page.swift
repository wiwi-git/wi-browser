import AppKit
import WebKit

/// 보고 있는 페이지에 하는 일. 메뉴와 도구 막대가 부른다.
extension BrowserWindow {
    func go(_ text: String) {
        let url = AddressInput.url(from: text, search: store.preferences.values.search) { store.bookmarks.named($0)?.url }
        guard var tab = store.selected, let url else {
            return notice = Notice("열 수 없는 주소입니다. 주소나 검색할 말을 다시 확인해 주세요.")
        }
        // 넘긴 탭에서 직접 다른 곳으로 가려면 먼저 되찾는다.
        if tab.isGiven { tab = agents.takeBack(tab) }
        notice = nil
        tab.clearError()
        tab.webView.load(URLRequest(url: url))
        window.makeFirstResponder(tab.webView)
    }

    @objc func back() {
        if let tab = store.selected, tab.page.isUnsafe { return tab.page.leaveUnsafe() }
        if !leaveGivenSite(to: page?.backForwardList.backItem) { page?.goBack() }
    }

    @objc func forward() { if !leaveGivenSite(to: page?.backForwardList.forwardItem) { page?.goForward() } }

    /// 넘긴 탭에서 사용자가 다른 사이트로 가려 하면 먼저 되찾는다.
    func leaveGivenSite(to item: WKBackForwardListItem?) -> Bool {
        guard let item, store.selected?.ai?.staysOnSite(item.url) == false else { return false }
        go(item.url.absoluteString)
        return true
    }

    @objc func reload() {
        guard let tab = store.selected else { return }
        // 열지 못한 페이지는 새로고침할 문서가 없으므로 주소를 다시 연다.
        if tab.loadError != nil, let url = tab.shownURL { tab.webView.load(URLRequest(url: url)) } else { tab.webView.reload() }
        tab.clearError()
    }

    @objc func stop() { page?.stopLoading() }
    @objc func zoomIn() { zoom(1) }

    @objc func zoomOut() { zoom(-1) }
    @objc func zoomReset() { zoom(nil) }

    /// 본문을 크게 보는 동안에는 그 글자 크기를 바꾼다. nil이면 처음 크기로 돌린다.
    func zoom(_ step: Int?) {
        guard let tab = store.selected else { return }
        if tab.showsReader {
            let reader = store.reader
            if let step { reader.resize(step, in: store.allTabs) } else { reader.change(.init(theme: reader.style.theme), in: store.allTabs) }
            return Announcer.say("글자 크기 \(Int(reader.style.size))")
        }
        store.siteZoom.step(step, in: tab, of: store.allTabs)
        store.reader.refresh(store.allTabs)
        Announcer.say("확대 \(Int((tab.webView.pageZoom * 100).rounded()))%")
    }

    /// 보고 있는 페이지. 열지 못한 화면에서는 주소창과 다른 앞 페이지가 남아 있을 수 있어 뺀다.
    var bookmarkable: (url: URL, title: String)? {
        guard let tab = store.selected, tab.loadError == nil, let url = tab.url, url.recordable != nil else { return nil }
        return (url, tab.title)
    }

    @objc func toggleBookmark() {
        guard let page = bookmarkable else { return notice = Notice("이 페이지는 북마크에 넣을 수 없습니다.") }
        report(store.bookmarks.toggle(page.url, title: page.title))
    }

    @objc func toggleReader() {
        guard let tab = store.selected else { return }
        // 읽던 문장은 바뀌는 화면에 없다.
        store.readAloud.stop(for: tab.webView)
        if store.reader.isOn(tab) {
            store.reader.close(tab)
            return Announcer.say("원래 페이지")
        }
        Task {
            await store.reader.open(tab)
            guard tab.readerURL != nil else { return }
            Announcer.say("본문 크게 보기")
            // 화살표와 스페이스로 바로 넘길 수 있게 한다.
            if tab === store.selected { window.makeFirstResponder(tab.webView) }
        }
    }

    func setReaderTheme(_ theme: Reader.Theme) {
        store.reader.change(.init(size: store.reader.style.size, theme: theme), in: store.allTabs)
    }

    /// 보고 있는 페이지를 읽는다. 이미 읽고 있으면 멈추거나 이어 읽는다.
    @objc func readAloud() {
        let readAloud = store.readAloud
        // 읽을 것이 없는 새 탭에서는 다른 탭의 읽기를 멈추거나 잇는다.
        if readAloud.isOn(store.selected) || store.selected?.isBlank != false { return readAloud.toggle() }
        for browser in all { browser.describer.stopSpeaking() }
        if let tab = store.selected { Task { await readAloud.start(tab) } }
    }

    @objc func stopReading() { store.readAloud.stop() }

    @objc func toggleFloatingVideo() {
        Task {
            switch await store.floatingVideo.toggle(store.selected) {
            case .opened: Announcer.say("영상을 작은 창으로 띄웠습니다")
            case .closed: Announcer.say("작은 창을 닫았습니다")
            case .busy: break
            case .noVideo: notice = Notice("작은 창으로 띄울 영상이 없습니다. 내 탭에서 영상을 재생한 뒤 다시 눌러 주세요.")
            case .refused: notice = Notice("이 영상은 작은 창으로 띄우지 못했습니다.")
            }
        }
    }

    @objc func describeScreen() {
        if describer.state != .hidden { return describer.close() }
        if let tab = store.selected { describer.describe(tab) }
    }

    func speakDescription() {
        // 두 목소리가 겹치지 않게 한다.
        store.readAloud.stop()
        for browser in all where browser !== self { browser.describer.stopSpeaking() }
        describer.speak()
    }

    @objc func translateSelection() {
        guard let text = (page as? UserMenuWebView)?.selectedText else {
            return notice = Notice("페이지에서 번역할 글을 먼저 골라 주세요.")
        }
        notice = nil
        translate(text)
    }
}
