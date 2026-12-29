import Foundation
import WiProtocol

/// 도구 호출 하나. 도구는 이것을 통해서만 탭을 찾고, 권한을 얻고, 결과를 만든다.
@MainActor
struct ToolCall {
    let store: TabStore
    let session: Session
    let arguments: ToolArguments

    // MARK: 값

    /// 지정한 탭. 생략하면 마지막으로 쓴 탭이다.
    func tab() throws -> Tab {
        guard let id = arguments.integer("tab") else {
            guard let tab = session.currentTab else { throw ToolError("no_tab", "열린 탭이 없습니다. navigate로 시작하세요.") }
            return tab
        }
        guard let tab = store.tabs.first(where: { $0.id == id && $0.owner === session }) else {
            throw ToolError("no_tab", "이 세션이 연 탭이 아닙니다: \(id)")
        }
        session.currentTab = tab
        return tab
    }

    func ref() throws -> ElementRef { try parse(arguments.string("ref")) }

    func optionalRef(_ name: String = "ref") throws -> ElementRef? { try arguments.string(name).map(parse) }

    func required(_ name: String) throws -> String {
        guard let value = arguments.string(name) else { throw ToolError("bad_arguments", "\(name)이(가) 필요합니다.") }
        return value
    }

    private func parse(_ ref: String?) throws -> ElementRef {
        guard let ref, let parsed = ElementRef(ref) else {
            throw ToolError("bad_ref", "ref는 snapshot이 준 e12 또는 f1e2 형식이어야 합니다.")
        }
        return parsed
    }

    /// 활동 패널에 지금 하는 일을 덧붙인다. 입력한 글 자체는 넘기지 않는다.
    func note(_ detail: String) { session.note(detail) }

    // MARK: 권한

    func checkRead(_ tab: Tab) throws { try store.gate.checkRead(tab.host) }

    /// 무엇을 누르는지 앱이 직접 확인하고 권한을 검사한다. 사용자를 기다리는 동안 내용이 바뀌면 거절한다.
    func authorize(_ tab: Tab, key: String? = nil, _ read: () async throws -> Intent) async throws {
        while true {
            let intent = try await read()
            let risk = Risk.of(intent, key: key)
            let top = tab.host
            var hosts = [top]
            if let inner = intent.host, !inner.isEmpty, inner != top { hosts.append(inner) }
            guard try await store.gate.checkAct(session, hosts: hosts, intent: intent, risk: risk) else { return }
            // 사이트만 허용받았으면, 기다리는 동안 버튼이 바뀌었을 수 있으니 처음부터 다시 본다.
            if risk == nil { continue }
            guard tab.host == top, try await read() == intent else {
                throw ToolError("stale_ref", "승인을 기다리는 동안 페이지가 바뀌어 실행하지 않았습니다. snapshot을 다시 호출하세요.")
            }
            tab.lastApproval = .now
            return
        }
    }

    // MARK: 조작

    /// 조작하고, 바뀐 부분을 돌려준다.
    func act(on tab: Tab, _ action: () async throws -> Void) async throws -> ToolOutput {
        let before = tab.lastSnapshot
        try await perform(on: tab, action)
        return try await changes(in: tab, since: before)
    }

    /// 사용자가 쓰던 입력 위치를 지키면서 조작한다.
    func perform(on tab: Tab, _ action: () async throws -> Void) async throws {
        let window = tab.webView.window
        let responder = window?.firstResponder
        defer {
            if store.selected !== tab, let responder, window?.firstResponder === tab.webView {
                window?.makeFirstResponder(responder)
            }
        }
        try Task.checkCancellation()
        try await action()
        try await Task.sleep(for: .milliseconds(100))
    }

    func press(_ ref: ElementRef, in tab: Tab, count: Int = 1) async throws {
        let (point, spot) = try await PageReader.locate(ref, in: tab)
        try await press(at: point, box: spot.box?.rect, in: tab, count: count)
    }

    func press(at point: CGPoint, box: CGRect?, in tab: Tab, count: Int = 1) async throws {
        await pointCursor(in: tab, at: point, box: box)
        try Task.checkCancellation()
        try await InputDriver.click(at: point, in: tab.webView, count: count)
    }

    /// 지금 선택된 곳에 키를 보낸다. 무엇이 키를 받는지 보고 권한을 검사한다.
    func pressKey(_ key: String, in tab: Tab) async throws {
        try await authorize(tab, key: key) { try await PageReader.focused(tab) }
        try await perform(on: tab) { try InputDriver.press(key, in: tab.webView) }
    }

    func focus(_ ref: ElementRef, in tab: Tab) async throws {
        try await press(ref, in: tab)
        for _ in 0..<20 {
            try await Task.sleep(for: .milliseconds(50))
            if try await PageReader.hasFocus(ref, in: tab) { return }
        }
        throw ToolError("no_focus", "입력칸이 선택되지 않았습니다. snapshot을 다시 확인하세요.")
    }

    func pointCursor(in tab: Tab, at point: CGPoint, box: CGRect?) async {
        let scale = tab.scale
        let watched = store.selected === tab && tab.webView.window?.occlusionState.contains(.visible) == true
        await tab.cursor?.move(
            to: CGPoint(x: point.x * scale, y: point.y * scale),
            box: box?.applying(CGAffineTransform(scaleX: scale, y: scale)), watched: watched)
    }
}
