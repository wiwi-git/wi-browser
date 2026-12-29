import AppKit
import Carbon.HIToolbox
import WebKit
import WiProtocol

/// 웹뷰에 네이티브 이벤트를 직접 전달한다. 시스템 포인터를 움직이거나 앱을 앞으로 가져오지 않는다.
@MainActor
enum InputDriver {
    private static var eventNumber = 0
    /// WebKit은 페이지가 쓰지 않은 키를 앱으로 다시 보낸다. 사용자의 입력과 구분하려고 보낸 시각을 기억한다.
    private static var sentKeys: [TimeInterval] = []
    static func isOurs(_ event: NSEvent) -> Bool { sentKeys.contains(event.timestamp) }

    static func hover(at css: CGPoint, with permit: some InputPermit) throws {
        // 앱이 맨 앞이 아니면 WebKit은 단추를 누르지 않은 움직임을 페이지에 전하지 않는다.
        try send(.leftMouseDragged, at: css, to: permit.webView, count: 0)
    }

    static func click(at css: CGPoint, count: Int = 1, with permit: some InputPermit) async throws {
        let webView = permit.webView
        try send(.mouseMoved, at: css, to: webView, count: 0)
        for index in 1...count {
            try send(.leftMouseDown, at: css, to: webView, count: index)
            // 도중에 멈춰도 버튼을 누른 채로 두지 않는다.
            try? await Task.sleep(for: .milliseconds(30))
            try send(.leftMouseUp, at: css, to: webView, count: index)
        }
    }

    private static func send(_ type: NSEvent.EventType, at css: CGPoint, to webView: WKWebView, count: Int) throws {
        guard let window = webView.window else { throw ToolError("not_ready", "탭이 창에 붙어 있지 않습니다.") }
        let scale = webView.pageZoom * webView.magnification
        var local = CGPoint(x: css.x * scale, y: css.y * scale)
        if !webView.isFlipped { local.y = webView.bounds.height - local.y }
        eventNumber += 1
        guard
            let event = NSEvent.mouseEvent(
                with: type, location: webView.convert(local, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: eventNumber, clickCount: count, pressure: type == .leftMouseDown ? 1 : 0)
        else { throw ToolError("input_failed", "마우스 이벤트를 만들지 못했습니다.") }
        switch type {
        case .leftMouseDown: webView.mouseDown(with: event)
        case .leftMouseUp: webView.mouseUp(with: event)
        case .leftMouseDragged: webView.mouseDragged(with: event)
        default: webView.mouseMoved(with: event)
        }
    }

    /// 포커스된 칸의 글을 바꾼다. 입력기가 글을 확정할 때와 같은 경로를 쓴다.
    static func insert(_ text: String, replacing: Bool, with permit: some InputPermit) throws {
        let webView = permit.webView
        guard let client = webView as? any NSTextInputClient else {
            throw ToolError("input_failed", "글을 넣을 수 없습니다.")
        }
        if replacing {
            webView.perform(#selector(NSResponder.selectAll(_:)), with: nil)
        } else {
            client.doCommand(by: #selector(NSResponder.moveToEndOfDocument(_:)))
        }
        if text.isEmpty {
            if replacing { client.doCommand(by: #selector(NSResponder.deleteBackward(_:))) }
        } else {
            client.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        }
    }

    private static let keys: [String: (code: Int, characters: String)] = [
        "enter": (kVK_Return, "\r"), "tab": (kVK_Tab, "\t"), "escape": (kVK_Escape, "\u{1B}"), "space": (kVK_Space, " "),
        "backspace": (kVK_Delete, "\u{7F}"), "delete": (kVK_ForwardDelete, "\u{F728}"),
        "arrowup": (kVK_UpArrow, "\u{F700}"), "arrowdown": (kVK_DownArrow, "\u{F701}"),
        "arrowleft": (kVK_LeftArrow, "\u{F702}"), "arrowright": (kVK_RightArrow, "\u{F703}"),
        "home": (kVK_Home, "\u{F729}"), "end": (kVK_End, "\u{F72B}"),
        "pageup": (kVK_PageUp, "\u{F72C}"), "pagedown": (kVK_PageDown, "\u{F72D}"),
    ]
    private static let modifiers: [String: NSEvent.ModifierFlags] = [
        "shift": .shift, "cmd": .command, "meta": .command, "ctrl": .control, "control": .control,
        "alt": .option, "option": .option,
    ]

    /// `Enter`, `Shift+Tab` 같은 이름을 해석한다. 글자 키는 비밀번호 칸 검사를 피할 수 있어 받지 않는다.
    static func parseKey(_ name: String) throws -> (code: Int, characters: String, flags: NSEvent.ModifierFlags) {
        var parts = name.lowercased().split(separator: "+").map(String.init)
        guard let last = parts.popLast(), let key = keys[last] else {
            throw ToolError("bad_key", "모르는 키입니다: \(name). 글자는 type을 쓰세요. 쓸 수 있는 키: \(keys.keys.sorted().joined(separator: ", "))")
        }
        var flags: NSEvent.ModifierFlags = []
        for part in parts {
            guard let flag = modifiers[part] else { throw ToolError("bad_key", "모르는 보조 키입니다: \(part)") }
            flags.insert(flag)
        }
        // 화살표처럼 기능 키 영역의 글자를 쓰는 키에는 기능 키 표시가 붙는다.
        if key.characters.unicodeScalars.first!.value >= 0xF700 { flags.insert(.function) }
        return (key.code, key.characters, flags)
    }

    static func press(_ name: String, with permit: some InputPermit) throws {
        let webView = permit.webView
        let key = try parseKey(name)
        guard let window = webView.window else { return }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard
                let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: key.flags,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    characters: key.characters, charactersIgnoringModifiers: key.characters, isARepeat: false,
                    keyCode: UInt16(key.code))
            else { throw ToolError("input_failed", "키 이벤트를 만들지 못했습니다.") }
            sentKeys = sentKeys.suffix(20) + [event.timestamp]
            if type == .keyDown { webView.keyDown(with: event) } else { webView.keyUp(with: event) }
        }
    }
}
