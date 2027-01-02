import AppKit
import Foundation
import Testing
import WebKit
import WiProtocol

@testable import WiBrowser

/// 탭과 이동. 창을 쓰는 테스트는 모두 이 묶음에 넣어 하나씩 돌린다.
@MainActor @Suite(.serialized)
struct BrowserTests {
    let paths: AppPaths
    let browser: BrowserWindow
    var agents: Agents { browser.agents }
    var store: TabStore { browser.store }

    init() {
        _ = NSApplication.shared
        paths = AppPaths(testDirectory: NSTemporaryDirectory() + "wi-" + UUID().uuidString)
        browser = BrowserWindow(agents: Agents(store: TabStore(paths: paths)))
        store.restore()
    }

    @Test func 탭을_닫으면_내_탭을_고르고_마지막이면_새로_연다() {
        let first = store.selected!
        let session = Session(id: 1)
        let ai = agents.open(nil, for: session)
        session.currentTab = ai
        #expect(store.selected === first)
        browser.newTab()
        browser.closeTab()
        #expect(store.selected === first)
        browser.closeTab()
        #expect(store.selected !== ai && store.selected !== first)
        #expect(store.tabs.count == 2)
        store.close(ai)
        #expect(session.currentTab == nil)
    }

    @Test func 개인과_AI_프로필은_쿠키를_나눈다() async throws {
        let server = try await TestServer([
            "/set": (html + "\r\nSet-Cookie: login=personal; Path=/", "<title>설정</title>"),
            "/get": (html, "<title>{{cookie}}</title>"),
        ])
        let mine = store.selected!
        mine.webView.load(URLRequest(url: server.url("/set")))
        await eventually("쿠키 설정") { mine.title == "설정" }
        mine.webView.load(URLRequest(url: server.url("/get")))
        await eventually("개인 탭에는 쿠키가 있다") { mine.title.contains("login=personal") }
        let ai = agents.open(server.url("/get"), for: Session(id: 1))
        await eventually("AI 탭에는 쿠키가 없다") { ai.title == "cookie: 없음" }
        // 개인 탭에는 읽기 스크립트가 없다.
        let script = try? await mine.webView.callAsyncJavaScript(
            "return typeof globalThis.__wi", in: nil, contentWorld: PageWorld.shared)
        #expect(script as? String == "undefined")
    }

    @Test func 파일을_받고_같은_이름은_덮어쓰지_않는다() async throws {
        let server = try await TestServer([
            "/f": ("Content-Type: text/plain\r\nContent-Disposition: attachment; filename=\"a.txt\"", "내용")
        ])
        for count in 1...2 {
            store.selected!.webView.load(URLRequest(url: server.url("/f")))
            await eventually("다운로드 \(count)") {
                store.downloads.items.count == count && store.downloads.items.allSatisfy { $0.state == .done }
            }
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: paths.downloads).sorted()
        #expect(names == ["a 2.txt", "a.txt"])
        let file = URL(filePath: paths.downloads + "/a.txt")
        #expect(try String(contentsOf: file, encoding: .utf8) == "내용")
        #expect(try file.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties != nil)
        #expect(store.selected!.loadError == nil)
    }

    @Test func 다시_켜면_내_탭과_방문_기록이_돌아온다() async throws {
        let server = try await TestServer(["/1": (html, "<title>하나</title>"), "/2": (html, "<title>둘</title>")])
        let tab = store.selected!
        tab.webView.load(URLRequest(url: server.url("/1")))
        await eventually("첫 페이지") { tab.title == "하나" && !tab.isLoading }
        tab.webView.load(URLRequest(url: server.url("/2")))
        await eventually("둘째 페이지") { tab.title == "둘" && !tab.isLoading }
        agents.open(server.url("/1"), for: Session(id: 1))
        let other = store.open(server.url("/1"), select: true)
        await eventually("다른 탭") { other.title == "하나" }
        store.data.save()

        let again = TabStore(paths: paths)
        again.restore()
        #expect(again.tabs.map(\.title) == ["둘", "하나"])
        #expect(again.selected === again.tabs[1])
        let restored = again.tabs[0]
        #expect(restored.webView.url == nil, "고르기 전에는 불러오지 않는다")
        // 불러오지 않은 탭도 다시 저장된다.
        again.data.save()
        again.select(restored)
        await eventually("복원한 페이지") { restored.webView.title == "둘" }
        await eventually("뒤로 갈 수 있다") { restored.canGoBack }
        let mode = try FileManager.default.attributesOfItem(atPath: paths.tabs)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func 웹_프로세스가_죽으면_다시_연다() async throws {
        let server = try await TestServer(["/": (html, "<title>살아있음</title>")])
        let tab = store.selected!
        tab.webView.load(URLRequest(url: server.url("/")))
        await eventually("처음 열기") { tab.title == "살아있음" && !tab.isLoading }
        func pid() -> pid_t { tab.webView.value(forKey: "_webProcessIdentifier") as? pid_t ?? 0 }
        let first = pid()
        try #require(first > 0)
        kill(first, SIGKILL)
        await eventually("자동으로 다시 열림") { pid() > 0 && pid() != first && tab.webView.title == "살아있음" }
        #expect(tab.loadError == nil)
        try await Task.sleep(for: .milliseconds(300))
        kill(pid(), SIGKILL)
        await eventually("반복되면 멈추고 알림") { tab.loadError != nil }
    }

    @Test func 페이지에서_글을_찾는다() async throws {
        let server = try await TestServer(["/": (html, "<title>글</title>거북선은 군함이다")])
        browser.go(server.url("/").absoluteString)
        await eventually("열기") { store.selected!.title == "글" && !store.selected!.isLoading }
        browser.find.text = "군함"
        await browser.find.find()
        #expect(!browser.find.isMissed)
        browser.find.text = "비행기"
        await browser.find.find()
        #expect(browser.find.isMissed)
    }

    @Test func 열지_못한_주소를_알리고_다시_시도한다() async throws {
        let server = try await TestServer(["/": (html, "<title>열림</title>")])
        let tab = store.selected!
        browser.go("http://127.0.0.1:59999/")
        await eventually("오류 표시") { tab.loadError != nil }
        #expect(tab.shownURL?.port == 59999)
        browser.reload()
        #expect(tab.loadError == nil)
        await eventually("다시 시도하고 또 실패") { tab.loadError != nil }
        browser.go(server.url("/").absoluteString)
        await eventually("다른 주소는 열림") { tab.title == "열림" && tab.loadError == nil && tab.failedURL == nil }
    }
}
