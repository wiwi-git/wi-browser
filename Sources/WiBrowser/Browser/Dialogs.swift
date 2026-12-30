import AppKit
import WebKit

/// 웹페이지가 요청한 창을 앱의 시트로 띄운다. 테스트에서는 파일 선택만 바꿔 끼운다.
@MainActor
enum Dialogs {
    static func pickFiles(_ parameters: WKOpenPanelParameters, in window: NSWindow) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        return await panel.beginSheetModal(for: window) == .OK ? panel.urls : nil
    }

    /// 확인을 누르면 입력한 글(입력칸이 없으면 빈 글), 취소하면 nil.
    static func message(
        _ text: String, from host: String, buttons: [String], input: String?, in window: NSWindow
    ) async -> String? {
        let alert = NSAlert()
        alert.messageText = "\(host)의 메시지"
        alert.informativeText = String(text.prefix(2000))
        buttons.forEach { alert.addButton(withTitle: $0) }
        let field = input.map { addField($0, to: alert) }
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn ? field?.stringValue ?? "" : nil
    }

    private static func addField(_ text: String, to alert: NSAlert) -> NSTextField {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = text
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        return field
    }

    /// 되돌리기 어렵거나 조심할 일을 하기 전에 묻는다.
    static func confirm(_ title: String, _ info: String, button: String, in window: NSWindow) async -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = info
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "취소")
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }

    /// 짧은 이름을 묻는다. 취소하거나 비우면 nil.
    static func name(_ title: String, _ current: String, button: String, in window: NSWindow) async -> String? {
        let name = await text(title, current, button: button, in: window)
        return name?.isEmpty == false ? name : nil
    }
    /// 비우고 확인하면 빈 글, 취소하면 nil.
    static func text(_ title: String, _ current: String, button: String, in window: NSWindow) async -> String? {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: "취소")
        let field = addField(current, to: alert)
        guard await alert.beginSheetModal(for: window) == .alertFirstButtonReturn else { return nil }
        return field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 서버가 요구한 이름과 비밀번호를 묻는다. 앱을 끌 때까지만 기억한다.
    static func credential(for challenge: URLAuthenticationChallenge, in window: NSWindow) async -> URLCredential? {
        let space = challenge.protectionSpace
        let alert = NSAlert()
        alert.messageText = "\(space.host)에 로그인"
        var info = challenge.previousFailureCount > 0 ? "이름이나 비밀번호가 맞지 않습니다. 다시 입력하세요." : "이 서버는 이름과 비밀번호가 필요합니다."
        if !space.receivesCredentialSecurely { info += "\n\n주의: 비밀번호가 암호화되지 않은 채 전송됩니다." }
        alert.informativeText = info
        alert.addButton(withTitle: "로그인")
        alert.addButton(withTitle: "취소")
        let user = NSTextField(frame: NSRect(x: 0, y: 32, width: 260, height: 24))
        user.placeholderString = "이름"
        user.stringValue = challenge.proposedCredential?.user ?? ""
        let password = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        password.placeholderString = "비밀번호"
        user.nextKeyView = password
        let fields = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 56))
        fields.subviews = [user, password]
        alert.accessoryView = fields
        alert.window.initialFirstResponder = user
        guard await alert.beginSheetModal(for: window) == .alertFirstButtonReturn else { return nil }
        return URLCredential(user: user.stringValue, password: password.stringValue, persistence: .forSession)
    }
}
