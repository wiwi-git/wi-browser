import AppKit
import Foundation
import Testing
import WebKit
import WiProtocol

@testable import WiBrowser

/// 본문 크게 보기와 사이트별 확대.
extension BrowserTests {
    private static let story = """
        <!doctype html><html lang=ko><title>글</title>
        <style>* { color: red !important; font-size: 9px !important } div { display: none !important } main, main div { display: block !important }</style>
        <nav>메뉴 하나</nav><main><h1 onclick="document.title='눌림'">큰 제목</h1><script>window.ran = (window.ran ?? 0) + 1</script>
        <p id=first>첫 문단은 <a href="/b">다른 글</a>과 <a href="#here">여기</a>를 가리킨다. <a href="javascript:document.title='x'">코드</a></p>
        <p>물은 H<sub>2</sub>O이다.</p><button>버튼</button><p hidden>숨은 글</p><div><div>묶음 글</div></div>
        <p>\(String(repeating: "본문을 본문답게 길게 만드는 문장입니다. ", count: 40))</p></main></html>
        """
    private func reader(_ code: String, _ tab: Tab) async throws -> String {
        "\(try await tab.webView.callAsyncJavaScript("const r = globalThis.__reader; return String(\(code))", contentWorld: ArticleScript.world) ?? "")"
    }
    private func page(_ code: String, _ tab: Tab) async throws -> String {
        "\(try await tab.webView.callAsyncJavaScript("return String(\(code))", contentWorld: .page) ?? "")"
    }
    private func open(_ url: URL, _ title: String) async -> Tab {
        let tab = store.selected!
        tab.webView.load(URLRequest(url: url))
        await eventually("페이지") { tab.title == title && !tab.isLoading }
        return tab
    }

    @Test func 본문만_크게_덮고_끄면_그대로_돌아온다() async throws {
        let server = try await TestServer(["/a": (html, Self.story), "/b": (html, "<title>나</title><p>다른 문서")])
        let tab = await open(server.url("/a"), "글"), before = try await page("document.documentElement.outerHTML", tab)
        await store.reader.open(tab)
        #expect(tab.readerURL != nil && store.reader.problem == nil)
        let text = try await reader("r.article.textContent", tab)
        #expect(text.contains("큰 제목") && text.contains("묶음 글") && text.contains("H2O"))
        #expect(!text.contains(/메뉴|버튼|숨은|window/))
        // 스크립트와 이벤트는 따라오지 않고, 다른 글로 가는 링크만 남는다.
        #expect(try await page("window.ran", tab) == "1")
        #expect(try await reader("r.article.querySelectorAll('[onclick],script,style').length", tab) == "0")
        #expect(try await reader("[...r.article.querySelectorAll('a')].map(a => a.textContent).join()", tab) == "다른 글")
        // 페이지의 !important가 섞이지 않는다.
        let shown = try await reader("[getComputedStyle(r.article).fontSize, getComputedStyle(r.article).color, getComputedStyle(r.page).backgroundColor, r.page.clientHeight === innerHeight].join('|')", tab)
        #expect(shown == "28px|rgb(255, 255, 255)|rgb(0, 0, 0)|true")
        #expect(try await page("document.elementFromPoint(50, 50).localName + document.body.inert + typeof __reader", tab) == "wi-readerfalseundefined")
        store.reader.close(tab)
        #expect(try await page("document.body.inert", tab) == "false")
        #expect(try await page("document.documentElement.outerHTML", tab) == before)
        #expect(try await page("document.adoptedStyleSheets.length", tab) == "0")
    }

    @Test func 크게_보는_동안_확대는_글자_크기를_바꾸고_다음에도_이어진다() async throws {
        let server = try await TestServer(["/a": (html, Self.story)])
        let tab = await open(server.url("/a"), "글")
        browser.zoomIn()
        #expect(tab.webView.pageZoom > 1.05)
        browser.toggleReader()
        await eventually("크게 보기") { tab.readerURL != nil }
        browser.zoomIn()
        browser.setReaderTheme(.yellowOnBlack)
        // 페이지의 배율과 겹쳐 커지지 않는다.
        let size = try await reader("parseFloat(getComputedStyle(r.article).fontSize)", tab)
        #expect(abs(Double(size)! * tab.webView.pageZoom - 34) < 0.5)
        #expect(try await reader("getComputedStyle(r.article).color", tab) == "rgb(255, 255, 0)")
        #expect(Reader(paths: paths).style == .init(size: 34, theme: .yellowOnBlack))
        for _ in 0..<20 { browser.zoomIn() }
        #expect(store.reader.style.size == Reader.sizes.last)
        browser.zoomReset()
        #expect(store.reader.style == .init(theme: .yellowOnBlack) && tab.webView.pageZoom > 1.05)
        browser.toggleReader()
        #expect(tab.readerURL == nil)
    }

    @Test func 크게_보는_글은_다른_글로_가면_닫힌다() async throws {
        let server = try await TestServer(["/a": (html, Self.story), "/b": (html, "<title>나</title><p>다른 문서")])
        let tab = await open(server.url("/a"), "글")
        await store.reader.open(tab)
        _ = try await page("history.pushState({}, '', '#x')", tab)
        try await Task.sleep(for: .milliseconds(200))
        #expect(tab.readerURL != nil)
        _ = try await page("history.pushState({}, '', '/c')", tab)
        await eventually("주소만 바뀜") { tab.readerURL == nil }
        #expect(try await page("document.body.inert", tab) == "false")
        // 덮은 채로 떠났다가 뒤로 와도 원래 페이지가 나온다.
        await store.reader.open(tab)
        #expect(tab.readerURL != nil)
        _ = await open(server.url("/b"), "나")
        #expect(tab.readerURL == nil)
        await store.reader.open(tab)
        #expect(tab.readerURL == nil && store.reader.problem != nil)
        browser.back()
        await eventually("뒤로") { tab.title == "글" && !tab.isLoading }
        #expect(try await page("document.body.inert + document.elementFromPoint(50, 50).closest('html > *').localName", tab) == "falsebody")
    }

    @Test func 크게_보는_화면을_소리로_읽고_칠한다() async throws {
        let server = try await TestServer(["/a": (html, Self.story)])
        let tab = await open(server.url("/a"), "글")
        await store.reader.open(tab)
        let article = try await ArticleScript.article(in: tab.webView), sentences = ReadAloud.sentences(article.blocks, page: "ko")
        #expect(sentences.first?.text == "큰 제목")
        let last = sentences.last!
        #expect(await ArticleScript.mark(last.range, block: last.block, token: article.token, in: tab.webView))
        #expect(try await reader("[...CSS.highlights.get('wi-reading')].every(h => r.article.contains(h.startContainer))", tab) == "true")
        try await Task.sleep(for: .seconds(1))
        #expect(Double(try await reader("r.page.scrollTop", tab))! > 100)
    }

    @Test func AI의_탭은_덮지_않는다() async throws {
        let server = try await TestServer(["/a": (html, Self.story)])
        let tab = store.open(server.url("/a"), profile: .ai, rules: AITabRules(session: Session(id: 1), agents: agents), select: true)
        await eventually("페이지") { tab.title == "글" && !tab.isLoading }
        await store.reader.open(tab)
        #expect(tab.readerURL == nil && store.reader.problem != nil)
        browser.zoomIn()
        #expect(tab.webView.pageZoom > 1.05 && store.siteZoom.zoom(for: tab.url) == 1)
    }

    @Test func 확대_배율을_사이트마다_기억한다() async throws {
        let server = try await TestServer(["/a": (html, "<title>가</title>"), "/b": (html, "<title>나</title>")])
        let other = URL(string: server.url("/a").absoluteString.replacing("127.0.0.1", with: "localhost"))!
        let tab = await open(server.url("/a"), "가")
        let second = store.open(server.url("/b"), select: false)
        await eventually("둘째 탭") { second.title == "나" && !second.isLoading }
        browser.zoomIn()
        browser.zoomIn()
        let zoom = tab.webView.pageZoom
        #expect(zoom == 1.25 && second.webView.pageZoom == zoom)
        tab.webView.load(URLRequest(url: other))
        await eventually("다른 사이트") { tab.webView.url?.host() == "localhost" && !tab.isLoading }
        #expect(tab.webView.pageZoom == 1)
        _ = await open(server.url("/b"), "나")
        #expect(tab.webView.pageZoom == zoom && SiteZoom(paths: paths, preferences: store.preferences).zoom(for: tab.url) == zoom)
        browser.zoomOut()
        browser.zoomOut()
        #expect(tab.webView.pageZoom == 1 && SiteZoom(paths: paths, preferences: store.preferences).zoom(for: tab.url) == 1)
        // 끝까지 키웠다가 그만큼 줄이면 처음으로 돌아온다.
        for _ in 0..<7 { browser.zoomIn() }
        browser.zoomIn()
        #expect(tab.webView.pageZoom == 3)
        for _ in 0..<7 { browser.zoomOut() }
        #expect(tab.webView.pageZoom == 1)
        // 간 곳이 드러나므로 방문 기록과 함께 지운다.
        browser.zoomIn()
        store.data.clearHistory()
        #expect(store.history.visits.isEmpty && SiteZoom(paths: paths, preferences: store.preferences).zoom(for: tab.url) == 1)
    }

    @Test func 다른_탭에서_확대해도_크게_보는_글자는_그대로다() async throws {
        let server = try await TestServer(["/a": (html, Self.story), "/b": (html, "<title>나</title>")])
        let tab = await open(server.url("/a"), "글")
        await store.reader.open(tab)
        let second = store.open(server.url("/b"), select: true)
        await eventually("둘째 탭") { second.title == "나" && !second.isLoading }
        browser.zoomIn()
        browser.zoomIn()
        let size = try await reader("parseFloat(getComputedStyle(r.article).fontSize)", tab)
        #expect(tab.webView.pageZoom == 1.25 && abs(Double(size)! * 1.25 - 28) < 0.1)
    }

    @Test func 크게_보는_화면은_페이지가_건드리지_못한다() async throws {
        let body = Self.story.replacing("</main>", with: "<button id=here>자리</button></main><dialog id=ad><p>동의</p></dialog><script>window.hits = 0; for (const t of ['click', 'keydown']) document.addEventListener(t, () => hits++)</script>")
        let server = try await TestServer(["/a": (html, body)])
        let tab = await open(server.url("/a"), "글")
        // 페이지가 먼저 모달을 띄워 두었어도 그 위에서 쓸 수 있다.
        _ = try await page("(here.focus(), ad.showModal())", tab)
        _ = try await page("ad.close()", tab)
        #expect(try await page("document.activeElement.id", tab) == "here")
        _ = try await page("ad.showModal()", tab)
        await store.reader.open(tab)
        #expect(try await page("document.elementFromPoint(200, 200).shadowRoot === null && document.elementFromPoint(200, 200) === document.documentElement.lastElementChild", tab) == "true")
        #expect(try await reader("r.shadow.activeElement === r.page", tab) == "true")
        _ = try await reader("r.article.querySelector('h1').dispatchEvent(new MouseEvent('click', { bubbles: true, composed: true }))", tab)
        #expect(try await page("hits", tab) == "0")
        // 페이지가 지워도 되돌아온다.
        _ = try await page("document.documentElement.lastElementChild.remove()", tab)
        try await Task.sleep(for: .milliseconds(200))
        #expect(try await reader("r.page.open && r.page.isConnected", tab) == "true")
        store.reader.close(tab)
        _ = try await page("ad.close()", tab)
        // 닫으면 보던 자리로 돌아간다.
        await store.reader.open(tab)
        #expect(try await page("document.activeElement.id === 'here'", tab) == "false")
        store.reader.close(tab)
        #expect(try await page("document.activeElement.id", tab) == "here")
    }

    @Test func 여는_사이에_다시_누르면_켜지지_않는다() async throws {
        let server = try await TestServer(["/a": (html, Self.story)])
        let tab = await open(server.url("/a"), "글")
        let opening = Task { await store.reader.open(tab) }
        while !store.reader.isOn(tab) { await Task.yield() }
        #expect(tab.readerURL == nil)
        browser.toggleReader()
        await opening.value
        #expect(tab.readerURL == nil && !store.reader.isOn(tab))
        #expect(try await page("document.documentElement.children.length", tab) == "2")
        // `#/`로 화면을 바꾸는 사이트에서는 앞의 글이 남지 않는다.
        _ = try await page("history.pushState({}, '', '#/1')", tab)
        await eventually("주소") { tab.url?.fragment() == "/1" }
        await store.reader.open(tab)
        #expect(tab.readerURL != nil)
        _ = try await page("history.pushState({}, '', '#/2')", tab)
        await eventually("닫힘") { tab.readerURL == nil }
    }

    @Test func 프레임에_든_글도_크게_보고_소리로_읽는다() async throws {
        let server = try await TestServer([
            "/a": (html, "<!doctype html><title>겉</title><style>body{margin:0}iframe{width:100%;height:3000px;border:0}</style><p>메뉴</p><iframe src=/in></iframe>"),
            "/set": (html, "<title>틀</title><frameset><frame src=/in></frameset>"),
            "/in": (html, Self.story.replacing("\"/b\"", with: "b")),
        ])
        for (path, title) in [("/a", "겉"), ("/set", "틀")] {
            let tab = await open(server.url(path), title)
            await eventually("안쪽 글") { !tab.isLoading }
            let article = try await ArticleScript.article(in: tab.webView), sentences = ReadAloud.sentences(article.blocks, page: "ko")
            #expect(sentences.first?.text == "큰 제목", "\(path)")
            let last = sentences.last!
            #expect(await ArticleScript.mark(last.range, block: last.block, token: article.token, in: tab.webView), "\(path)")
            #expect(try await page("frames[0].CSS.highlights.size", tab) == "1", "\(path)")
            ArticleScript.clear(in: tab.webView)
            #expect(try await page("frames[0].document.adoptedStyleSheets.length", tab) == "0", "\(path)")
            await store.reader.open(tab)
            #expect(tab.readerURL != nil, "\(path)")
            #expect(try await reader("r.article.querySelector('a').href.endsWith('/b') && r.page.clientHeight === innerHeight", tab) == "true", "\(path)")
            store.reader.close(tab)
        }
    }

    @Test func 메뉴가_본문보다_길어도_본문을_고른다() async throws {
        let menu = (0..<200).map { "<li><a href=/\($0)>메뉴에 있는 긴 이름의 항목 \($0)</a>" }.joined()
        let text = "<p>\(String(repeating: "본문을 본문답게 길게 만드는 문장입니다. ", count: 20))</p>"
        let server = try await TestServer([
            "/a": (html, "<!doctype html><title>글</title><main><ul>\(menu)</ul><article>\(text)</article></main>"),
            // 아무 표시가 없고, 배치에 표를 쓴 사이트.
            "/b": (html, "<!doctype html><title>표</title><div><ul>\(menu)</ul></div><div><div>작은 글</div><table><tr><td>\(text)\(text)<table><tr><th>항목<th>값<tr><td>가<td>나</table></table></div>"),
            // 제목과 링크뿐인 목록.
            "/c": (html, "<!doctype html><title>목록</title><main><ul>\(menu)</ul></main>"),
        ])
        for (path, title) in [("/a", "글"), ("/b", "표"), ("/c", "목록")] {
            let tab = await open(server.url(path), title)
            await store.reader.open(tab)
            #expect(tab.readerURL != nil, "\(path)")
            #expect(try await reader("r.article.textContent.includes('메뉴에 있는')", tab) == (path == "/c" ? "true" : "false"), "\(path)")
            if path == "/b" { #expect(try await reader("r.article.querySelectorAll('table').length + '/' + r.article.querySelectorAll('td').length", tab) == "1/2") }
            store.reader.close(tab)
        }
    }
}
