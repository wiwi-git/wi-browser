import AppKit
import WiProtocol

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var browser: BrowserWindow?
    private var terminate: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let store = TabStore()
        do {
            try ControlServer(router: ToolRouter(store: store)).start()
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(1)
        }
        let browser = BrowserWindow(store: store)
        self.browser = browser
        NSApp.mainMenu = MainMenu.make(browser)
        store.restore()
        // kill로 끝낼 때도 탭과 쿠키를 저장하고 끝낸다.
        signal(SIGTERM, SIG_IGN)
        terminate = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        terminate?.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
        terminate?.resume()
        // 창만 띄우고 앱을 앞으로 가져오지는 않는다.
        browser.window.orderFront(nil)
        // 검증용: 최소화한 상태, 또는 포커스는 뺏지 않고 창만 맨 위에 둔 상태로 시작한다.
        if CommandLine.arguments.contains("--minimized") { browser.window.miniaturize(nil) }
        store.followsAI = CommandLine.arguments.contains("--follow-ai")
        if CommandLine.arguments.contains("--on-top") { browser.window.orderFrontRegardless() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) {
        browser?.store.save()
        unlink(ControlSocket.path)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
