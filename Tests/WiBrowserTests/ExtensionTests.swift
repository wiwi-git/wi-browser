import AppKit
import Foundation
import Testing
import WebKit
import WiProtocol

@testable import WiBrowser

/// 표준 웹 확장과 광고 차단.
extension BrowserTests {
    private var extensions: Extensions { store.extensions }
    private var root: URL { URL(filePath: paths.extensions) }

    /// 배경을 바꾸는 작은 확장을 만든다.
    private func makeExtension(_ manifest: String = "", script: String = "document.documentElement.dataset.ext = 'on'") throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ext-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try """
            {"manifest_version": 3, "name": "시험 확장", "version": "1.2", "description": "시험",
             "content_scripts": [{"matches": ["<all_urls>"], "js": ["a.js"]}] \(manifest)}
            """.write(to: folder.appending(path: "manifest.json"), atomically: true, encoding: .utf8)
        try script.write(to: folder.appending(path: "a.js"), atomically: true, encoding: .utf8)
        return folder
    }

    private func value(_ tab: Tab, _ script: String) async -> String {
        (try? await tab.webView.evaluateJavaScript(script)) as? String ?? "nil"
    }

    /// 광고를 부르는 페이지. 실제 광고 서버에는 닿지 않도록, 막히지 않으면 연결이 바로 끊기는 주소를 쓴다.
    private func adPage() async throws -> TestServer {
        try await TestServer(["/": (html, """
            <title>글</title><ins class=adsbygoogle id=ad style="display:block;height:90px">광고</ins><p>본문</p>
            <script>window.states = []; const s = document.createElement('script');
            s.onerror = () => states.push('blocked'); s.src = 'https://ad.daum.net:1/x.js'; document.head.append(s);</script>
            """)])
    }

    @Test func 광고_차단은_내_탭과_AI_탭에서_돌고_끌_수_있다() async throws {
        await extensions.start()
        #expect(extensions.items.map(\.name) == ["광고 차단"] && extensions.items[0].loadError == nil, "\(extensions.items)")
        let server = try await adPage(), mine = store.selected!
        mine.webView.load(URLRequest(url: server.url("/")))
        await eventually("내 탭") { mine.title == "글" && !mine.isLoading }
        #expect(await value(mine, "getComputedStyle(ad).display") == "none")
        let ai = agents.open(server.url("/"), for: trusted(1))
        await eventually("AI 탭") { ai.title == "글" && !ai.isLoading }
        #expect(await value(ai, "getComputedStyle(ad).display") == "none")

        await extensions.setEnabled(AdBlock.id, false)
        mine.webView.reload()
        try await Task.sleep(for: .seconds(1))
        #expect(await value(mine, "getComputedStyle(ad).display") == "block")
        // 끈 것은 다시 켜도 이어진다.
        let again = Extensions(paths: paths)
        await again.start()
        #expect(again.items.map(\.isEnabled) == [false])
    }

    @Test func 광고_서버의_요청을_막는다() async throws {
        await extensions.start()
        let ads = try await TestServer(["/kas/x.js": ("Content-Type: text/javascript", "window.adLoaded = 1"), "/ok.js": ("Content-Type: text/javascript", "window.okLoaded = 1")])
        // 규칙은 그대로 두고 주소만 시험 서버로 바꾼 확장으로, 막는 것과 막지 않는 것을 함께 본다.
        let folder = FileManager.default.temporaryDirectory.appending(path: "ads-" + UUID().uuidString)
        try AdBlock.write(await AdBlock.files([]), to: folder)
        let rules = folder.appending(path: "rules.json")
        let text = try String(contentsOf: rules, encoding: .utf8)
        #expect(text.contains("doubleclick.net") && text.contains("||t1.daumcdn.net/kas/"))
        try text.replacing("||t1.daumcdn.net/kas/", with: "||localhost^*/kas/").write(to: rules, atomically: true, encoding: .utf8)
        try await extensions.add(extensions.prepare(folder))
        let base = ads.url("").absoluteString.replacing("127.0.0.1", with: "localhost")
        let server = try await TestServer(["/": (html, "<title>글</title><script src='\(base)/kas/x.js'></script><script src='\(base)/ok.js'></script>")])
        let mine = store.selected!
        mine.webView.load(URLRequest(url: server.url("/")))
        await eventually("열림") { mine.title == "글" && !mine.isLoading }
        #expect(await value(mine, "String(window.adLoaded) + window.okLoaded") == "undefined1")
        withExtendedLifetime(ads) {}
    }

    @Test func 사이트마다_광고_차단을_끄고_켠다() async throws {
        await extensions.start()
        var popup: NSPopover?
        browser.window.contentView?.layoutSubtreeIfNeeded()
        let server = try await adPage(), mine = store.selected!
        mine.webView.load(URLRequest(url: server.url("/")))
        await eventually("열림") { mine.title == "글" && !mine.isLoading }
        // 창이 보여야 팝업도 실제로 뜨고 닫힌다. 앞으로 가져오지는 않는다.
        browser.window.orderFront(nil)
        defer { browser.window.orderOut(nil) }
        let show = extensions.showPopup
        for (label, shown) in [("이 사이트에서 끄기", "block"), ("이 사이트에서 켜기", "none")] {
            popup = nil
            // 툴바가 하는 대로 실제로 띄우면서 받아 둔다.
            extensions.showPopup = { show($0); popup = $0 }
            browser.runExtension(AdBlock.id)
            await eventually("창이 뜬다") { popup != nil }
            let view = try #require(popup?.contentViewController?.view.firstWebView)
            try await Task.sleep(for: .seconds(0.7))
            #expect((try? await view.evaluateJavaScript("toggle.textContent + host.textContent")) as? String == label + "127.0.0.1")
            _ = try? await view.evaluateJavaScript("toggle.click(); 1")
            try await Task.sleep(for: .seconds(1.2))
            #expect(await value(mine, "getComputedStyle(ad).display") == shown, "\(label)")
            #expect(popup?.isShown == true)
            popup?.close()
            // WebKit은 닫은 직후 1초 안쪽의 누름을 버린다.
            try await Task.sleep(for: .seconds(1.2))
        }
    }

    /// 광고 목록의 문법. 실제 목록은 저장소에 넣지 않으므로 직접 지은 줄로 본다.
    private var sampleList: String {
        """
        [Adblock Plus 2.0]
        ||localhost^$third-party
        ||ads.example^$popup
        ||own.example^$~third-party,script
        /banner/*/ad-$image,domain=a.example|~b.a.example
        /regex[0-9]+/$script
        ||x.example^$rewrite=abp-resource:blank
        @@/kas/good.js$script
        ##.generic-ad
        ##a[href^="https://ads.example/"]
        ##.bad{color:red}
        127.0.0.1##.site-ad
        127.0.0.1,other.example##.kept
        127.0.0.1#@#.kept
        other.example#?#.x:has-text(광고)
        ~127.0.0.1,~own.example##.common
        ##.pair-a,.pair-b
        /track/$domain=한글.example
        @@||hide.example^$generichide
        """
    }

    @Test func 목록의_문법을_규칙으로_바꾼다() throws {
        let list = FilterRules([sampleList])
        #expect(list.hosts.values.flatMap { $0 }.sorted() == ["own.example"])
        #expect(list.selectors == [".generic-ad", #"a[href^="https://ads.example/"]"#, ".common", ".pair-a,.pair-b"])
        #expect(list.siteSelectors["127.0.0.1"] == [".site-ad", ".kept"] && list.siteSelectors["other.example"] == [".kept"])
        #expect(list.unhidden == ["hide.example"])
        #expect(list.siteExceptions == ["127.0.0.1": [".kept", ".common"], "own.example": [".common"]])
        // 못 옮기는 사이트에만 걸린 규칙이 모든 사이트에 걸리면 안 된다.
        #expect(!list.patterns.contains { $0.filter == "/track/" })
        let conditions = list.rules(from: 5).map { $0["condition"] as! [String: Any] }
        let banner = try #require(conditions.first { $0["urlFilter"] as? String == "/banner/*/ad-" })
        #expect(banner["resourceTypes"] as? [String] == ["image"] && banner["initiatorDomains"] as? [String] == ["a.example"])
        #expect(banner["excludedInitiatorDomains"] as? [String] == ["b.a.example"])
        let own = try #require(conditions.first { $0["requestDomains"] as? [String] == ["own.example"] })
        #expect(own["domainType"] as? String == "firstParty" && own["resourceTypes"] as? [String] == ["script"])
        #expect(!conditions.contains { ($0["resourceTypes"] as? [String])?.contains("main_frame") == true })
        // 옮길 수 없는 줄은 버린다.
        #expect(!conditions.contains { ["x.example", "ads.example"].contains(($0["requestDomains"] as? [String])?.first) })
        #expect(Set(list.rules(from: 5).map { $0["id"] as! Int }).count == conditions.count)
    }

    @Test func 받은_목록으로_막고_숨긴다() async throws {
        await extensions.start()
        let ads = try await TestServer([
            "/ad.js": ("Content-Type: text/javascript", "window.ad = 1"), "/kas/good.js": ("Content-Type: text/javascript", "window.good = 1"),
        ])
        let base = ads.url("").absoluteString.replacing("127.0.0.1", with: "localhost")
        let server = try await TestServer(["/": (html, """
            <title>글</title><div class=site-ad id=a>광고</div><div class=kept id=b>글</div><div class=common id=c>글</div><div class=generic-ad id=d>광고</div><div class=pair-b id=e>광고</div>
            <script src='\(base)/ad.js'></script><script src='\(base)/kas/good.js'></script>
            """)])
        let mine = store.selected!, sample = sampleList
        func state() async throws -> String {
            mine.webView.load(URLRequest(url: server.url("/")))
            try await Task.sleep(for: .seconds(1.5))
            return await value(mine, "[window.ad, window.good, ...[a, b, c, d, e].map(x => getComputedStyle(x).display)].join()")
        }
        #expect(try await state() == "1,1,block,block,block,block,block")
        #expect(extensions.filters.map(\.source.id) == ["easylist", "youslist"])
        extensions.filters[0].minimum = 5
        extensions.filters[0].download = { _ in Data(sample.utf8) }
        // 하나를 받지 못해도 다른 목록은 쓴다.
        extensions.filters[1].download = { _ in throw URLError(.notConnectedToInternet) }
        await extensions.refreshFilters()
        #expect(extensions.filters[0].problem == nil && !extensions.filters[0].isStale)
        #expect(extensions.filters[1].problem?.contains("YousList") == true && extensions.filters[1].isStale)
        // WebKit은 새 규칙을 뒤에서 준비한다. 그 1초쯤 사이에 연 페이지에는 적용되지 않는다.
        try await Task.sleep(for: .seconds(2))
        #expect(try await state() == ",1,none,block,block,none,none")

        // 이상한 것을 받으면 쓰던 목록을 그대로 쓴다.
        extensions.filters[0].download = { _ in Data("<html>점검 중</html>".utf8) }
        await extensions.refreshFilters(force: true)
        #expect(extensions.filters[0].problem?.contains("광고 목록이 아닙니다") == true)
        #expect(try await state() == ",1,none,block,block,none,none")
        withExtendedLifetime(ads) {}
    }

    @Test func 추가한_확장은_내_탭에서만_돌고_지울_수_있다() async throws {
        await extensions.start()
        let source = try makeExtension(", \"permissions\": [\"cookies\", \"storage\"]")
        let candidate = try await extensions.prepare(source)
        #expect(candidate.name == "시험 확장" && candidate.version == "1.2")
        #expect(candidate.access.count == 2 && candidate.access[0].contains("모든 웹사이트") && candidate.access[1].contains("쿠키"), "\(candidate.access)")
        #expect(extensions.items.count == 1)
        try await extensions.add(candidate)
        #expect(extensions.items.last?.loadError == nil)

        let server = try await TestServer(["/": (html, "<title>글</title>")]), mine = store.selected!
        mine.webView.load(URLRequest(url: server.url("/")))
        await eventually("내 탭") { mine.title == "글" && !mine.isLoading }
        #expect(await value(mine, "String(document.documentElement.dataset.ext)") == "on")
        let ai = agents.open(server.url("/"), for: trusted(1))
        await eventually("AI 탭") { ai.title == "글" && !ai.isLoading }
        #expect(await value(ai, "String(document.documentElement.dataset.ext)") == "undefined")
        #expect(extensions.canRun(candidate.id, in: mine) && !extensions.canRun(candidate.id, in: ai))

        await extensions.remove(candidate.id)
        await extensions.remove(AdBlock.id)
        #expect(extensions.items.map(\.id) == [AdBlock.id])
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == [AdBlock.id])
        mine.webView.reload()
        try await Task.sleep(for: .seconds(1))
        #expect(await value(mine, "String(document.documentElement.dataset.ext)") == "undefined")
    }

    @Test func 압축한_확장도_받고_이상한_것은_거절한다() async throws {
        let files = FileManager.default, source = try makeExtension(), zip = source.path + ".zip"
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--keepParent", source.path, zip]
        try process.run()
        process.waitUntilExit()
        let candidate = try await extensions.prepare(URL(filePath: zip))
        #expect(candidate.name == "시험 확장")
        extensions.discard(candidate)

        let linked = try makeExtension()
        try files.createSymbolicLink(at: linked.appending(path: "secret.txt"), withDestinationURL: URL(filePath: "/etc/hosts"))
        let empty = files.temporaryDirectory.appending(path: "empty-" + UUID().uuidString)
        try files.createDirectory(at: empty, withIntermediateDirectories: true)
        let text = source.appending(path: "a.js")
        for (bad, reason) in [(linked, "링크"), (empty, "manifest.json"), (text, "압축")] {
            do {
                _ = try await extensions.prepare(bad)
                Issue.record("\(reason) 때문에 거절해야 한다")
            } catch { #expect(error.localizedDescription.contains(reason), "\(error.localizedDescription)") }
        }
        // 거절하거나 취소한 것은 남기지 않는다.
        #expect(try files.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test func 복원하기_전에는_지난_탭을_덮어쓰지_않는다() throws {
        let server = URL(string: "https://example.com/")!
        store.open(server, select: true)
        store.save()
        let next = TabStore(paths: paths)
        next.save()
        next.restore()
        #expect(next.tabs.contains { $0.url == server })
    }
}

extension NSView {
    fileprivate var firstWebView: WKWebView? { self as? WKWebView ?? subviews.lazy.compactMap(\.firstWebView).first }
}
