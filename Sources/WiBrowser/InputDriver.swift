import AppKit
import Carbon.HIToolbox
import WebKit
import WiProtocol

/// 웹뷰에 네이티브 이벤트를 직접 전달한다. 시스템 포인터를 움직이거나 앱을 앞으로 가져오지 않는다.
@MainActor
enum InputDriver {
    private static var eventNumber = 0

    static func click(at css: CGPoint, in webView: WKWebView, count: Int = 1) async throws {
        try send(.mouseMoved, at: css, to: webView, count: 0)
        for index in 1...count {
            try send(.leftMouseDown, at: css, to: webView, count: index)
            try await Task.sleep(for: .milliseconds(30))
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
        default: webView.mouseMoved(with: event)
        }
    }

    /// 포커스된 칸의 글을 바꾼다. 입력기가 글을 확정할 때와 같은 경로를 쓴다.
    static func insert(_ text: String, replacing: Bool, in webView: WKWebView) throws {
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

    static func pressReturn(in webView: WKWebView) throws {
        guard let window = webView.window else { return }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard
                let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: "\r",
                    charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: UInt16(kVK_Return))
            else { throw ToolError("input_failed", "키 이벤트를 만들지 못했습니다.") }
            if type == .keyDown { webView.keyDown(with: event) } else { webView.keyUp(with: event) }
        }
    }
}
