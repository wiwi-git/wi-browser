import AppKit
import Foundation
import Testing
import WebKit
import WiProtocol

@testable import WiBrowser

/// 어떤 목록을 받으려 했는지.
private actor Asked {
    private var ids: Set<String> = []
    func add(_ id: String) { ids.insert(id) }
    func take() -> Set<String> { defer { ids = [] }; return ids }
}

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

    /// 광고를 숨기는 규칙은 127.0.0.1 같은 주소에서 쉰다. 광고 차단을 볼 때는 사이트 이름을 쓴다.
    private func site(_ server: TestServer, _ path: String = "/") -> URL {
        URL(string: server.url(path).absoluteString.replacing("127.0.0.1", with: "site.localhost"))!
    }

    private func value(_ tab: Tab, _ script: String) async -> String {
        (try? await tab.webView.evaluateJavaScript(script)) as? String ?? "nil"
    }

    private func adPage() async throws -> TestServer {
        try await TestServer(["/": (html, "<!doctype html><title>글</title><ins class=adsbygoogle id=ad style=\"display:block;height:90px\">광고</ins><p>본문</p>")])
    }

    /// 새 문서가 다 열릴 때까지 기다린다.
    private func reload(_ tab: Tab) async {
        _ = try? await tab.webView.evaluateJavaScript("window.isOld = 1")
        tab.webView.reload()
        for _ in 0..<100 where await value(tab, "String(window.isOld) + document.readyState") != "undefinedcomplete" { try? await Task.sleep(for: .milliseconds(50)) }
    }

    @Test func 광고_차단은_내_탭과_AI_탭에서_돌고_끌_수_있다() async throws {
        await extensions.start()
        #expect(extensions.items.map(\.name) == ["광고 차단"] && extensions.items[0].loadError == nil, "\(extensions.items)")
        let server = try await adPage(), mine = store.selected!
        mine.webView.load(URLRequest(url: site(server)))
        await eventually("내 탭") { mine.title == "글" && !mine.isLoading }
        #expect(await value(mine, "getComputedStyle(ad).display") == "none")
        let ai = agents.open(site(server), for: trusted(1))
        await eventually("AI 탭") { ai.title == "글" && !ai.isLoading }
        #expect(await value(ai, "getComputedStyle(ad).display") == "none")
        // 개발 중인 화면이나 공유기 설정에서는 숨기지 않는다.
        mine.webView.load(URLRequest(url: server.url("/")))
        await eventually("127.0.0.1") { mine.url?.host() == "127.0.0.1" && mine.title == "글" && !mine.isLoading }
        #expect(await value(mine, "getComputedStyle(ad).display") == "block")

        try await extensions.setEnabled(AdBlock.id, false)
        await reload(mine)
        #expect(await value(mine, "getComputedStyle(ad).display") == "block")
        // 끈 것은 다시 켜도 이어진다.
        let again = Extensions(paths: paths)
        await again.start()
        #expect(again.items.map(\.isEnabled) == [false])
    }

    @Test func 광고_서버의_요청을_막는다() async throws {
        await extensions.start()
        let ads = try await TestServer(["/kas/x.js": ("Content-Type: text/javascript", "window.adLoaded = 1"), "/page": (html, "<title>광고 회사</title><script src='/ok.js'></script>"), "/ok.js": ("Content-Type: text/javascript", "window.okLoaded = (window.okLoaded || 0) + 1")])
        // 규칙은 그대로 두고 주소만 시험 서버로 바꾼 확장으로, 막는 것과 막지 않는 것을 함께 본다.
        let folder = FileManager.default.temporaryDirectory.appending(path: "ads-" + UUID().uuidString)
        try AdBlock.write(await AdBlock.files([]), to: folder)
        let rules = folder.appending(path: "rules.json")
        let text = try String(contentsOf: rules, encoding: .utf8)
        #expect(text.contains("doubleclick.net") && text.contains("||t1.daumcdn.net/kas/"))
        // 서버 이름으로 막는 규칙은 /kas/가 아닌 주소로 따로 본다.
        try text.replacing("||t1.daumcdn.net/kas/", with: "||localhost^*/kas/").replacing("\"doubleclick.net\"", with: "\"blocked.localhost\"").write(to: rules, atomically: true, encoding: .utf8)
        try await extensions.add(extensions.prepare(folder))
        let base = ads.url("").absoluteString.replacing("127.0.0.1", with: "localhost")
        let server = try await TestServer(["/": (html, "<title>글</title><script src='\(base)/kas/x.js'></script><script src='\(base)/ok.js'></script><script src='\(base.replacing("localhost", with: "blocked.localhost"))/ok.js'></script>")])
        let mine = store.selected!
        mine.webView.load(URLRequest(url: server.url("/")))
        await eventually("열림") { mine.title == "글" && !mine.isLoading }
        #expect(await value(mine, "String(window.adLoaded) + window.okLoaded") == "undefined1")
        // 그 서버의 페이지를 직접 열면 막지 않는다.
        mine.webView.load(URLRequest(url: URL(string: base.replacing("localhost", with: "blocked.localhost") + "/page")!))
        await eventually("직접 열림") { mine.title == "광고 회사" && !mine.isLoading }
        #expect(await value(mine, "String(window.okLoaded)") == "1")
        withExtendedLifetime(ads) {}
    }

    @Test func 사이트마다_광고_차단을_끄고_켠다() async throws {
        await extensions.start()
        var popup: NSPopover?
        browser.window.contentView?.layoutSubtreeIfNeeded()
        let server = try await adPage(), mine = store.selected!
        mine.webView.load(URLRequest(url: site(server)))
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
            #expect((try? await view.evaluateJavaScript("toggle.textContent + host.textContent")) as? String == label + "site.localhost")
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
        ||127.0.0.1^$third-party
        ||ads.example^$popup
        ||own.example^$~third-party,script
        /banner/*/ad-$image,domain=a.example|~b.a.example
        /regex[0-9]+/$script
        ||x.example^$rewrite=abp-resource:blank
        @@/kas/good.js$script
        ##.generic-ad
        ##a[href^="https://ads.example/"]
        ##.bad{color:red}
        site.localhost##.site-ad
        site.localhost,other.example##.kept
        site.localhost#@#.kept
        other.example#?#.x:has-text(광고)
        ~site.localhost,~own.example##.common
        ##.pair-a,.pair-b
        /track/$domain=한글.example
        a.example#@##promo
        a.example,~b.a.example##.mixed
        ##.broken[x
        ||doc.example^$document
        /Case/x$match-case
        ||short.example^$3p,xhr,important
        ||pop.example^$popup,3p
        short.example##+js(set, a, 1)
        short.example##.x:upward(2)
        @@||hide.example^$generichide
        @@$genericblock,generichide,domain=c.example|d.example
        @@||all.example^$elemhide
        @@||shop.example/order$document
        ~wrong.*##.everywhere
        """
    }

    @Test func 목록의_문법을_규칙으로_바꾼다() throws {
        let list = FilterRules([sampleList])
        #expect(list.hosts.values.flatMap { $0 }.sorted() == ["127.0.0.1", "own.example", "short.example"])
        #expect(list.selectors == [".generic-ad", #"a[href^="https://ads.example/"]"#, ".common", ".pair-a,.pair-b"])
        #expect(list.siteSelectors["site.localhost"] == [".site-ad", ".kept"] && list.siteSelectors["other.example"] == [".kept"])
        #expect(list.withoutCommon == ["hide.example", "c.example", "d.example"] && list.withoutHiding == ["all.example", "shop.example"])
        #expect(list.siteExceptions == ["site.localhost": [".kept", ".common"], "own.example": [".common"], "a.example": ["#promo"], "b.a.example": [".mixed"]])
        #expect(list.siteSelectors["a.example"] == [".mixed"])
        // 못 옮기는 사이트에만 걸린 규칙이 모든 사이트에 걸리면 안 된다.
        #expect(!list.patterns.contains { $0.filter == "/track/" })
        let conditions = list.rules(from: 5).map { $0["condition"] as! [String: Any] }
        let banner = try #require(conditions.first { $0["urlFilter"] as? String == "/banner/*/ad-" })
        #expect(banner["resourceTypes"] as? [String] == ["image"] && banner["initiatorDomains"] as? [String] == ["a.example"])
        #expect(banner["excludedInitiatorDomains"] as? [String] == ["b.a.example"])
        #expect(banner["isUrlFilterCaseSensitive"] as? Bool == false)
        #expect(conditions.contains { $0["urlFilter"] as? String == "/Case/x" && $0["isUrlFilterCaseSensitive"] as? Bool == true })
        let short = try #require(conditions.first { $0["requestDomains"] as? [String] == ["short.example"] })
        #expect(short["domainType"] as? String == "thirdParty" && short["resourceTypes"] as? [String] == ["xmlhttprequest"])
        #expect(list.siteSelectors["short.example"] == nil)
        let own = try #require(conditions.first { $0["requestDomains"] as? [String] == ["own.example"] })
        #expect(own["domainType"] as? String == "firstParty" && own["resourceTypes"] as? [String] == ["script"])
        // 바깥 페이지에 거는 것은 "이 페이지에서는 막지 말라"뿐이다.
        let pages = list.rules(from: 5).filter { (($0["condition"] as! [String: Any])["resourceTypes"] as! [String]).contains("main_frame") }
        #expect(pages.count == 1 && (pages[0]["action"] as? [String: String]) == ["type": "allowAllRequests"])
        // 옮길 수 없는 줄은 버린다.
        #expect(!conditions.contains { ["x.example", "ads.example", "doc.example", "pop.example"].contains(($0["requestDomains"] as? [String])?.first) })
        #expect(Set(list.rules(from: 5).map { $0["id"] as! Int }).count == conditions.count)
    }

    @Test func 받은_목록으로_막고_숨긴다() async throws {
        await extensions.start()
        let ads = try await TestServer([
            "/ad.js": ("Content-Type: text/javascript", "window.ad = 1"), "/kas/good.js": ("Content-Type: text/javascript", "window.good = 1"),
        ])
        let base = ads.url("").absoluteString
        let server = try await TestServer(["/": (html, """
            <!doctype html><title>글</title><div class=site-ad id=a>광고</div><div class=kept id=b>글</div><div class=common id=c>글</div><div class=generic-ad id=d>광고</div><div class=pair-b id=e>광고</div>
            <script src='\(base)/ad.js'></script><script src='\(base)/kas/good.js'></script>
            """)])
        let mine = store.selected!, sample = sampleList
        /// WebKit은 새 규칙을 뒤에서 준비하므로 바라는 상태가 될 때까지 새로 연다.
        func expect(_ wanted: String, at location: SourceLocation = #_sourceLocation) async throws {
            var seen = ""
            for _ in 0..<12 {
                mine.webView.load(URLRequest(url: site(server)))
                for _ in 0..<8 where seen != wanted {
                    try await Task.sleep(for: .milliseconds(150))
                    seen = await value(mine, "[window.ad, window.good, ...[a, b, c, d, e].map(x => getComputedStyle(x).display)].join()")
                }
                if seen == wanted { return }
            }
            #expect(seen == wanted, sourceLocation: location)
        }
        try await expect("1,1,block,block,block,block,block")
        #expect(Set(extensions.adBlock.lists.map(\.source.id)).count == extensions.adBlock.lists.count)
        for list in extensions.adBlock.lists { list.download = { _ in throw URLError(.notConnectedToInternet) } }
        extensions.adBlock.lists[0].minimum = 5
        extensions.adBlock.lists[0].download = { _ in Data(sample.utf8) }
        // 하나를 받지 못해도 다른 목록은 쓴다.
        await extensions.adBlock.refresh()
        #expect(extensions.adBlock.lists[0].problem == nil && !extensions.adBlock.lists[0].isStale)
        #expect(extensions.adBlock.lists[1].problem?.contains("한국") == true && extensions.adBlock.lists[1].isStale)
        try await expect(",1,none,block,block,none,none")

        // 이상한 것을 받으면 쓰던 목록을 그대로 쓴다.
        extensions.adBlock.lists[0].download = { _ in Data("<html>점검 중</html>".utf8) }
        await extensions.adBlock.refresh(force: true)
        #expect(extensions.adBlock.lists[0].problem?.contains("광고 목록이 아닙니다") == true)
        #expect((try String(contentsOfFile: extensions.adBlock.lists[0].path, encoding: .utf8)) == sample)
        try await expect(",1,none,block,block,none,none")

        // 목록을 끄면 그 규칙만 빠지고, 다시 켜도 이어진다.
        await extensions.adBlock.setList(extensions.adBlock.lists[0], false)
        try await expect("1,1,block,block,block,block,block")
        #expect(Extensions(paths: paths).adBlock.lists.filter { !$0.isEnabled }.map(\.source.id) == ["easylist"])
        await extensions.adBlock.setList(extensions.adBlock.lists[0], true)
        try await expect(",1,none,block,block,none,none")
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

        try await extensions.remove(candidate.id)
        try await extensions.remove(AdBlock.id)
        #expect(extensions.items.map(\.id) == [AdBlock.id])
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == [AdBlock.id])
        await reload(mine)
        #expect(await value(mine, "String(document.documentElement.dataset.ext)") == "undefined")
    }

    @Test func 보여준_권한만_주고_설정_화면은_내_탭만_본다() async throws {
        await extensions.start()
        let source = try makeExtension(#", "permissions": ["tabs", "cookies", "activeTab", "scripting", "nativeMessaging", "storage"], "optional_permissions": ["webNavigation"], "options_ui": {"page": "o.html"}"#)
        try "<meta charset=utf-8><title>설정</title>".write(to: source.appending(path: "o.html"), atomically: true, encoding: .utf8)
        let candidate = try await extensions.prepare(source)
        #expect(candidate.access.contains { $0.contains("버튼을 누른 탭") } && candidate.access.contains { $0.contains("스크립트 실행") })
        #expect(!ExtensionPackage.permissions(try await WKWebExtension(resourceBaseURL: source)).contains(.nativeMessaging))
        try await extensions.add(candidate)

        let server = try await TestServer(["/": ("Content-Type: text/html; charset=utf-8\r\nSet-Cookie: login=yes", "<title>글</title>")]), mine = store.selected!
        mine.webView.load(URLRequest(url: server.url("/")))
        await eventually("내 탭") { mine.title == "글" && !mine.isLoading }
        let ai = agents.open(URL(string: "about:blank#secret")!, for: trusted(1))
        extensions.openOptions(candidate.id)
        let options = try #require(store.selected)
        await eventually("설정 화면") { options.title == "설정" && !options.isLoading }
        let seen = try await options.webView.callAsyncJavaScript("""
            const tabs = await chrome.tabs.query({}), cookie = await chrome.cookies.get({ url, name: 'login' });
            await chrome.storage.local.set({ token: 1 });
            return [tabs.length, tabs.some(t => (t.url || '').includes('secret')), cookie && cookie.value].join();
            """, arguments: ["url": server.url("/").absoluteString], contentWorld: .page) as? String
        // 확장은 내 로그인을 볼 수 있다. AI 탭은 보이지 않고, 나중에 요구한 권한은 거절된다.
        #expect(seen == "2,false,yes")
        // evaluateJavaScript는 사용자가 누른 것으로 친다. 그래야 누르지 않아서가 아니라 앱이 거절한 것인지 안다.
        _ = try await options.webView.evaluateJavaScript("chrome.permissions.request({ permissions: ['webNavigation'] }).then(ok => { document.title = '더 준 권한 ' + ok }, e => { document.title = String(e) }); 1")
        await eventually("권한의 답") { options.title != "설정" }
        #expect(options.title == "더 준 권한 false")
        _ = try await options.webView.evaluateJavaScript("document.title = '설정'")
        await eventually("제목") { options.title == "설정" }

        ai.webView.load(URLRequest(url: try #require(options.url)))
        try await Task.sleep(for: .seconds(0.5))
        #expect(ai.title != "설정" && ai.webView.url?.isExtensionPage != true)

        // 새 창으로 여는 웹 주소는 보통 탭에 연다. 자기 페이지를 띄운 창은 저장하지 않는다.
        for script in ["window.open('\(server.url("/"))'); 1", "const a = document.createElement('a'); a.target = '_blank'; a.href = '\(server.url("/"))'; document.body.append(a); a.click(); 1"] {
            let before = Set(store.tabs.map(\.id))
            store.select(options)
            _ = try await options.webView.evaluateJavaScript(script)
            await eventually("보통 탭") { store.selected.map { !before.contains($0.id) && $0.title == "글" && !$0.usesExtensionConfiguration } == true }
            #expect(store.tabs.count == before.count + 1)
        }
        _ = try await options.webView.evaluateJavaScript("window.open('o.html?2'); 1")
        await eventually("띄운 창") { store.tabs.last?.title == "설정" }
        #expect(store.tabs.last?.usesExtensionConfiguration == true)
        store.select(options)

        // 설정 화면에서 웹 주소로 가면 보통 탭에 연다.
        browser.go(server.url("/").absoluteString)
        await eventually("새 탭") { store.selected !== options && store.selected?.title == "글" }
        #expect(store.selected?.usesExtensionConfiguration == false && options.title == "설정")
    }

    @Test func 꺼_둔_확장을_지워도_저장한_것이_남지_않는다() async throws {
        // 메모리에만 두는 저장소에는 기록이 보이지 않아 따로 정한 저장소를 쓴다.
        var separate = AppPaths(testDirectory: paths.support + "/stored")
        separate.testStore = UUID()
        let stored = Extensions(paths: separate), configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        stored.install(in: configuration, .personal)
        let candidate = try await stored.prepare(makeExtension(#", "permissions": ["storage"]"#, script: "chrome.storage.local.set({ token: 1 }).then(() => document.title = '저장함')"))
        try await stored.add(candidate)
        let server = try await TestServer(["/": (html, "<title>글</title>")]), view = WKWebView(frame: .zero, configuration: configuration)
        view.load(URLRequest(url: server.url("/")))
        await eventually("저장함") { view.title == "저장함" }
        let controller = try #require(configuration.webExtensionController), types = WKWebExtensionController.allExtensionDataTypes
        func size() async -> Int { await controller.dataRecords(ofTypes: types).filter { $0.uniqueIdentifier == candidate.id }.reduce(0) { $0 + Int($1.totalSizeInBytes) } }
        #expect(await size() > 0)
        try await stored.setEnabled(candidate.id, false)
        try await stored.remove(candidate.id)
        #expect(await size() == 0)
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

    @Test func 켜지_못한_광고_차단은_규칙을_만들면_켜진다() async throws {
        // 확장 폴더를 만들 수 없게 막았다가 치운다.
        try paths.prepare()
        try Data().write(to: root)
        for list in extensions.adBlock.lists { list.download = { _ in throw URLError(.notConnectedToInternet) } }
        await extensions.start()
        #expect(extensions.items[0].loadError != nil && extensions.adBlock.problem != nil)
        try FileManager.default.removeItem(at: root)
        await extensions.adBlock.refresh(force: true)
        #expect(extensions.items[0].loadError == nil && extensions.adBlock.problem == nil)
        #expect(extensions.canRun(AdBlock.id, in: store.selected))
    }

    @Test func 예외가_있는_사이트도_나머지는_바로_숨긴다() async throws {
        let files = try await AdBlock.files(["##.plain\n##.some\nsite.localhost#@#.some\n@@||none.example^$elemhide"])
        func text(_ name: String) throws -> String { String(decoding: try #require(files[name]), as: UTF8.self) }
        #expect(try text("hide.css").contains(".plain") && !text("hide.css").contains(".some"))
        #expect(try text("disputed.css").contains(".some") && !text("disputed.css").contains(".plain"))
        let scripts = try #require((JSONSerialization.jsonObject(with: Data(text("manifest.json").utf8)) as? [String: Any])?["content_scripts"] as? [[String: Any]])
        #expect(scripts[0]["exclude_matches"] as? [String] == ["*://*.none.example/*"])
        #expect(scripts[1]["exclude_matches"] as? [String] == ["*://*.none.example/*", "*://*.site.localhost/*"])
    }

    @Test func 받을_목록을_모으고_내용이_같으면_그대로_둔다() async throws {
        await extensions.start()
        let lists = extensions.adBlock.lists, stamp = root.appending(path: "adblock/stamp"), sample = sampleList
        let asked = Asked()
        for list in lists {
            let id = list.source.id
            list.minimum = 5
            list.download = { _ in
                await asked.add(id)
                return Data(sample.utf8)
            }
        }
        await extensions.adBlock.refresh()
        #expect(await asked.take() == Set(lists.map(\.source.id)))
        let first = try String(contentsOf: stamp, encoding: .utf8)
        await extensions.adBlock.refresh()
        #expect(await asked.take().isEmpty)
        // 하나가 낡으면 하루가 지난 것도 함께 받는다. 방금 받은 것은 받지 않는다.
        for (index, days) in [(0, 5.0), (1, 2.0), (2, 0.5)] {
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-days * 86400)], ofItemAtPath: lists[index].path)
        }
        let next = Extensions(paths: paths)
        for (list, old) in zip(next.adBlock.lists, lists) { (list.minimum, list.download) = (5, old.download) }
        await next.start()
        await next.adBlock.refresh()
        #expect(await asked.take() == Set(lists.prefix(2).map(\.source.id)))
        #expect(try String(contentsOf: stamp, encoding: .utf8) == first)
        // 꺼져 있으면 스스로 받지 않는다.
        try await next.setEnabled(AdBlock.id, false)
        try FileManager.default.setAttributes([.modificationDate: Date.distantPast], ofItemAtPath: lists[0].path)
        let off = Extensions(paths: paths)
        for (list, old) in zip(off.adBlock.lists, lists) { (list.minimum, list.download) = (5, old.download) }
        await off.start()
        await off.adBlock.refresh()
        #expect(await asked.take().isEmpty)
    }

    @Test func 추가한_확장은_이어지고_늘어난_권한은_주지_않는다() async throws {
        await extensions.start()
        let candidate = try await extensions.prepare(makeExtension(#", "permissions": ["storage"]"#))
        try await extensions.add(candidate)
        try await extensions.setEnabled(AdBlock.id, false)
        // 추가한 뒤에 파일이 바뀌어 더 요구한다.
        let manifest = root.appending(path: candidate.id + "/manifest.json")
        try String(contentsOf: manifest, encoding: .utf8).replacing(#"["storage"]"#, with: #"["storage", "cookies"]"#).write(to: manifest, atomically: true, encoding: .utf8)
        func reopen() async -> (Extensions, WKWebExtensionController) {
            let next = Extensions(paths: paths), configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            next.install(in: configuration, .personal)
            await next.start()
            return (next, configuration.webExtensionController!)
        }
        let (next, controller) = await reopen()
        #expect(next.items.map(\.isEnabled) == [false, true] && next.items[1].name == "시험 확장")
        let context = try #require(controller.extensionContexts.first)
        #expect(context.hasPermission(.storage) && !context.hasPermission(.cookies))

        // 목록이 깨져도 확장은 꺼진 채로 남아, 다시 켜거나 지울 수 있다.
        try Data("깨짐".utf8).write(to: URL(filePath: paths.extensionList))
        let (broken, empty) = await reopen()
        #expect(broken.items.map(\.isEnabled) == [true, false] && broken.items[1].name == "시험 확장")
        #expect(!empty.extensionContexts.contains { $0.uniqueIdentifier == candidate.id })
        try await broken.remove(candidate.id)
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: candidate.id).path))
    }

    @Test func 확장이_스스로_창을_띄우지_못하고_바뀐_것만_듣는다() async throws {
        await extensions.start()
        let source = try makeExtension(#", "permissions": ["tabs", "storage"], "action": {"default_popup": "p.html"}, "background": {"service_worker": "b.js"}"#)
        try "<title>창</title>".write(to: source.appending(path: "p.html"), atomically: true, encoding: .utf8)
        try """
            let seen = [];
            chrome.tabs.onUpdated.addListener((id, change) => { if (change.status === 'complete') seen.push(change.status); });
            chrome.runtime.onMessage.addListener((message, sender, reply) => {
              if (message === 'seen') { reply(seen); return; }
              chrome.action.openPopup().catch(() => {});
              reply('불림');
            });
            """.write(to: source.appending(path: "b.js"), atomically: true, encoding: .utf8)
        try """
            (async () => {
              // 막 켠 확장이 보낸 첫 답은 WebKit이 잃어버리곤 한다.
              let answer;
              while (!answer) { answer = await chrome.runtime.sendMessage('open'); await new Promise(done => setTimeout(done, 200)); }
              await new Promise(done => setTimeout(done, 700));
              document.title = answer + (await chrome.runtime.sendMessage('seen')).length;
            })();
            """.write(to: source.appending(path: "a.js"), atomically: true, encoding: .utf8)
        try await extensions.add(extensions.prepare(source))
        var shown = 0
        // 툴바가 나중에 그려지면 아래에서 바꾼 것을 되돌린다.
        browser.window.contentView?.layoutSubtreeIfNeeded()
        extensions.showPopup = { _ in shown += 1 }
        let server = try await TestServer(["/": (html, "<title>글</title>")]), mine = store.selected!
        mine.webView.load(URLRequest(url: server.url("/")))
        await eventually("답") { mine.title.hasPrefix("불림") }
        #expect(shown == 0)
        browser.runExtension(try #require(extensions.items.last?.id))
        await eventually("누르면 뜬다") { shown == 1 }
        // 확장이 깨어 있을 때 다시 열면, 다 열렸다는 것을 한 번만 더 듣는다.
        let before = try #require(Int(mine.title.dropFirst(2)))
        await reload(mine)
        await eventually("다시") { mine.title.hasPrefix("불림") }
        #expect(mine.title == "불림\(before + 1)")
    }

    @Test func 풀면_커지는_압축은_거절한다() async throws {
        let source = try makeExtension(), big = source.appending(path: "big.bin"), zip = source.path + ".zip"
        #expect(FileManager.default.createFile(atPath: big.path, contents: nil))
        let file = try FileHandle(forWritingTo: big)
        try file.truncate(atOffset: 260_000_000)
        try file.close()
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--keepParent", source.path, zip]
        try process.run()
        process.waitUntilExit()
        do {
            _ = try await extensions.prepare(URL(filePath: zip))
            Issue.record("너무 커서 거절해야 한다")
        } catch { #expect(error.localizedDescription.contains("너무 큽니다"), "\(error.localizedDescription)") }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test func 복원하기_전에_연_탭을_그대로_둔다() throws {
        store.restore()
        store.open(URL(string: "https://example.com/")!, select: true)
        store.data.save()
        let next = TabStore(paths: paths), mine = next.open(nil, select: true)
        next.restore()
        #expect(next.selected === mine && next.tabs.count > 1)
    }

    @Test func 복원하기_전에는_지난_탭을_덮어쓰지_않는다() throws {
        let server = URL(string: "https://example.com/")!
        store.open(server, select: true)
        store.data.save()
        let next = TabStore(paths: paths)
        next.data.save()
        next.restore()
        #expect(next.tabs.contains { $0.url == server })
    }
}

extension NSView {
    fileprivate var firstWebView: WKWebView? { self as? WKWebView ?? subviews.lazy.compactMap(\.firstWebView).first }
}
