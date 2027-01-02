import AppKit
import WiProtocol

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var browser: BrowserWindow?
    /// 탭을 되살린 뒤에 연다. 링크를 눌러 앱이 켜지면 창보다 먼저 온다.
    private var ready: Task<Void, Never>?
    private var waiting: [URL] = []
    private var terminate: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let store = TabStore(), agents = Agents(store: store)
        let browser = BrowserWindow(agents: agents)
        self.browser = browser
        NSApp.mainMenu = MainMenu.make(browser)
        let ready = Task {
            // 복원한 첫 페이지의 광고도 막도록 확장을 먼저 켠다.
            await store.extensions.start(within: .seconds(8))
            store.restore()
        }
        // 이미 켜진 앱이 있으면 여기서 끝난다. 그 앱이 쓰는 파일과 소켓을 건드리기 전이어야 한다.
        do {
            try ControlServer(router: ToolRouter(agents: agents), ready: ready).start()
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            return handOver(waiting)
        }
        self.ready = ready
        open(waiting)
        if !store.paths.isTest { browser.security.start() }
        // kill로 끝낼 때도 탭과 쿠키를 저장하고 끝낸다.
        signal(SIGTERM, SIG_IGN)
        terminate = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        terminate?.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        terminate?.resume()
        // 창만 띄우고 앱을 앞으로 가져오지는 않는다.
        browser.window.orderFront(nil)
        // 검증용: 최소화한 상태, 또는 포커스는 뺏지 않고 창만 맨 위에 둔 상태로 시작한다.
        if CommandLine.arguments.contains("--minimized") { browser.window.miniaturize(nil) }
        agents.followsAI = CommandLine.arguments.contains("--follow-ai")
        if CommandLine.arguments.contains("--connections") { browser.openConnections() }
        if CommandLine.arguments.contains("--on-top") { browser.window.orderFrontRegardless() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if ready == nil { waiting += urls } else { open(urls) }
    }
    private func open(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        Task {
            await ready?.value
            browser?.front.openFromOtherApp(urls)
        }
    }

    /// 이미 켜진 앱에 링크를 전하고 끝난다. 그냥 끝나면 누른 링크가 사라진다.
    private func handOver(_ urls: [URL]) {
        let other = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .first { $0.processIdentifier != getpid() }?.bundleURL
        guard !urls.isEmpty, let other else { exit(1) }
        NSWorkspace.shared.open(urls, withApplicationAt: other, configuration: NSWorkspace.OpenConfiguration()) { _, _ in exit(1) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { exit(1) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // 작은 창을 닫아도 첫 창이 최소화되어 있으면 끝내지 않는다.
        browser?.window.isVisible != true && browser?.window.isMiniaturized != true
    }
    func applicationWillTerminate(_ notification: Notification) {
        browser?.store.save()
        browser?.agents.log.flush()
        unlink(ControlSocket.path)
    }
}

/// 시트(연결 창, 로그인 창, 파일 선택)가 열려 있어도 종료할 수 있게 한다. 기본값으로는 ⌘Q도 무시된다.
final class BrowserApplication: NSApplication {
    override func terminate(_ sender: Any?) {
        for window in windows { window.preventsApplicationTerminationWhenModal = false }
        super.terminate(sender)
    }
}

let app = BrowserApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
