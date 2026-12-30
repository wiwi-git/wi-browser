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

    /// 마우스를 올리고 페이지가 반응할 틈을 준다.
    static func settle(at css: CGPoint, with permit: some InputPermit) async throws {
        try hover(at: css, with: permit)
        try await Task.sleep(for: .milliseconds(40))
    }

    /// 맥의 메뉴가 떠 있는 동안 단추를 떼면 WebKit이 그것을 버린다. 그러면 누른 요소가 마우스를 계속 붙잡아 다음 클릭이 그리로 간다.
    /// 메뉴가 언제 닫힐지는 맥이 바쁜 정도에 달렸으므로, 페이지가 받았는지 `hasReleased`로 묻고 받을 때까지 다시 뗀다.
    static func rightClick(at css: CGPoint, with permit: some InputPermit, hasReleased: @escaping @MainActor () async -> Bool) async throws {
        let webView = permit.webView
        guard webView is PageView else { throw ToolError("input_failed", "이 탭에서는 오른쪽 클릭을 할 수 없습니다.") }
        try hover(at: css, with: permit)
        try send(.rightMouseDown, at: css, to: webView, count: 1)
        // 도중에 멈춰도 단추를 누른 채로 두지 않게, 취소되지 않는 곳에서 끝낸다.
        try await Task { @MainActor in
            for _ in 0..<10 {
                try await Task.sleep(for: .milliseconds(30))
                try send(.rightMouseUp, at: css, to: webView, count: 1)
                for _ in 0..<6 {
                    if await hasReleased() { return }
                    try await Task.sleep(for: .milliseconds(30))
                }
            }
        }.value
    }

    /// 눌러서 옮긴 뒤 놓는다. 도중에 멈추면 처음 자리로 되돌리고, 단추는 페이지 밖에서 뗀다.
    /// 처음 자리에서 떼면 그 요소를 클릭한 것이 된다.
    /// `mayDrop`은 놓기 직전에 묻는다. 아니면 멈춘 것과 같게 끝내고 오류를 낸다.
    static func drag(
        from start: CGPoint, to end: CGPoint, with permit: some InputPermit, mayDrop: @MainActor () async -> Bool
    ) async throws {
        let webView = permit.webView
        guard let page = webView as? PageView, PageView.canCaptureDrags else {
            throw ToolError("input_failed", "이 탭에서는 끌 수 없습니다. 클릭이나 키보드로 할 수 있는지 보세요.")
        }
        let path = (1...12).map { step in
            let t = CGFloat(step) / 12
            return CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t)
        }
        let outside = CGPoint(x: -10, y: -10)
        try await page.capturingDrag {
            try hover(at: start, with: permit)
            try send(.leftMouseDown, at: start, to: webView, count: 1)
            // 조금만 움직여 보고, 페이지가 끌기를 시작했으면 그 뒤의 움직임은 보내지 않는다. 보내면 지나간 글자가 선택된다.
            let nudge = min(6 / max(hypot(end.x - start.x, end.y - start.y), 1), 1)
            let first = CGPoint(x: start.x + (end.x - start.x) * nudge, y: start.y + (end.y - start.y) * nudge)
            for (index, point) in ([first] + path).enumerated() where !Task.isCancelled && !page.hasCapturedDrag {
                try send(.leftMouseDragged, at: point, to: webView, count: 1)
                try? await Task.sleep(for: .milliseconds(index == 0 ? 120 : 20))
            }
            if !page.hasCapturedDrag { try? await Task.sleep(for: .milliseconds(150)) }
            var drops = false
            @MainActor func decide() async -> Bool {
                drops = Task.isCancelled ? false : await mayDrop() && !Task.isCancelled
                return drops
            }
            // 페이지가 `draggable` 요소로 끌기를 시작했으면 놓는 일도 따로 알려야 한다.
            // 그 뒤에도 단추는 뗀다. 떼지 않으면 페이지는 눌린 줄 알고 다음 누르기를 놓친다.
            if !(await page.dropCaptured(along: path.map { local($0, in: webView) }, mayDrop: decide)), !(await decide()) {
                try send(.leftMouseDragged, at: start, to: webView, count: 1)
            }
            try send(.leftMouseUp, at: drops ? end : outside, to: webView, count: 1)
            if !drops, !Task.isCancelled {
                throw ToolError("stale_ref", "끄는 동안 놓을 곳이 지워지는 자리 등으로 바뀌어 놓지 않았습니다. 꼭 필요하면 ask_user로 사용자에게 부탁하세요.")
            }
        }
    }

    /// CSS 좌표를 웹뷰의 좌표로 바꾼다.
    private static func local(_ css: CGPoint, in webView: WKWebView) -> CGPoint {
        let scale = webView.pageZoom * webView.magnification
        let point = CGPoint(x: css.x * scale, y: css.y * scale)
        return webView.isFlipped ? point : CGPoint(x: point.x, y: webView.bounds.height - point.y)
    }

    /// `nth`가 2면 앞의 클릭에 이은 더블클릭이 된다.
    static func click(at css: CGPoint, nth: Int = 1, with permit: some InputPermit) async throws {
        let webView = permit.webView
        try send(.mouseMoved, at: css, to: webView, count: 0)
        try send(.leftMouseDown, at: css, to: webView, count: nth)
        // 도중에 멈춰도 버튼을 누른 채로 두지 않는다.
        try? await Task.sleep(for: .milliseconds(30))
        try send(.leftMouseUp, at: css, to: webView, count: nth)
    }

    private static func send(_ type: NSEvent.EventType, at css: CGPoint, to webView: WKWebView, count: Int) throws {
        guard let window = webView.window else { throw ToolError("not_ready", "탭이 창에 붙어 있지 않습니다.") }
        eventNumber += 1
        guard
            let event = NSEvent.mouseEvent(
                with: type, location: webView.convert(local(css, in: webView), to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: eventNumber, clickCount: count, pressure: [.leftMouseDown, .leftMouseDragged, .rightMouseDown].contains(type) ? 1 : 0)
        else { throw ToolError("input_failed", "마우스 이벤트를 만들지 못했습니다.") }
        switch type {
        case .leftMouseDown: if let page = webView as? PageView { page.pressLeftForAI(event) } else { webView.mouseDown(with: event) }
        case .leftMouseUp: webView.mouseUp(with: event)
        case .leftMouseDragged: webView.mouseDragged(with: event)
        case .rightMouseDown: (webView as? PageView)?.pressRightForAI(event)
        case .rightMouseUp: webView.rightMouseUp(with: event)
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
