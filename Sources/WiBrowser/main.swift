import AppKit
import WiProtocol

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var browser: BrowserWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.menu()
        let store = TabStore()
        do {
            try ControlServer(router: ToolRouter(store: store)).start()
        } catch {
            FileHandle.standardError.write(Data("\(error)\n".utf8))
            exit(1)
        }
        let browser = BrowserWindow(store: store)
        self.browser = browser
        store.open(nil, owner: nil, select: true)
        // 창만 띄우고 앱을 앞으로 가져오지는 않는다.
        browser.window.orderFront(nil)
        if CommandLine.arguments.contains("--minimized") { browser.window.miniaturize(nil) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { unlink(ControlSocket.path) }

    private static func menu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let menu = NSMenu(title: title)
            for item in items { menu.addItem(withTitle: item.0, action: item.1, keyEquivalent: item.2) }
            main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        }
        add("wi-browser", [("wi-browser 종료", #selector(NSApplication.terminate(_:)), "q")])
        add("편집", [
            ("실행 취소", Selector(("undo:")), "z"), ("잘라내기", #selector(NSText.cut(_:)), "x"),
            ("복사", #selector(NSText.copy(_:)), "c"), ("붙여넣기", #selector(NSText.paste(_:)), "v"),
            ("전체 선택", #selector(NSText.selectAll(_:)), "a"),
        ])
        return main
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
