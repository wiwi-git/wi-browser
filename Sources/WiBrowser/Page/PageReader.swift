import Foundation
import WebKit
import WiProtocol

/// 격리된 월드의 스크립트를 불러 페이지를 읽고 요소의 위치를 찾는다.
@MainActor
enum PageReader {
    struct Failure: Decodable { var n: Int?; var role: String; var name: String }
    struct Spot: Decodable {
        var x: Double?
        var y: Double?
        var error: String?
        var by: Failure?
        var tag: String?
        var secret: Bool?
        var disabled: Bool?
        var editable: Bool?
        var name: String?
        var box: Box?
    }

    private static func run<T: Decodable>(
        _ type: T.Type, _ expression: String, _ arguments: [String: Any] = [:], in frame: WKFrameInfo?, of tab: Tab
    ) async throws -> T {
        let result = try await tab.webView.callAsyncJavaScript(
            "return globalThis.__wi ? JSON.stringify(\(expression)) : null",
            arguments: arguments, in: frame, contentWorld: TabStore.world)
        guard let json = result as? String else { throw ToolError("not_ready", "페이지가 아직 준비되지 않았습니다.") }
        return try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    static func snapshot(_ tab: Tab, root: ElementRef? = nil) async throws -> Snapshot {
        if let root {
            let (_, frame) = try await target(root, in: tab)
            let result = try await run(FrameSnapshot.self, "__wi.snapshot(n)", ["n": root.number], in: frame, of: tab)
            if result.error != nil { throw stale }
            return Snapshot(main: result, frames: [], numbers: tab.frameNumbers)
        }
        let main = try await run(FrameSnapshot.self, "__wi.snapshot(0)", in: nil, of: tab)
        var children: [FrameSnapshot] = []
        if main.items?.contains(where: { $0.k == .frame }) == true {
            for (token, frame) in tab.frames.filter({ !$0.value.isMainFrame }).prefix(40) {
                guard let child = try? await run(FrameSnapshot.self, "__wi.snapshot(0)", in: frame, of: tab),
                    child.token == token
                else {
                    tab.frames[token] = nil
                    continue
                }
                _ = tab.number(forFrame: token)
                children.append(child)
            }
        }
        return Snapshot(main: main, frames: children, numbers: tab.frameNumbers)
    }

    static let stale = ToolError("stale_ref", "페이지가 바뀌었습니다. snapshot을 다시 호출하세요.")

    /// ref가 마지막으로 돌려준 스냅샷의 문서에 속하는지 확인한다.
    private static func target(_ ref: ElementRef, in tab: Tab) async throws -> (token: String, frame: WKFrameInfo?) {
        guard let known = tab.lastSnapshot?.mainToken,
            let now = try? await run(String.self, "__wi.token", in: nil, of: tab), known == now
        else { throw stale }
        guard let number = ref.frame else { return (known, nil) }
        guard let token = tab.frameNumbers.first(where: { $0.value == number })?.key, let frame = tab.frames[token],
            (try? await run(String.self, "__wi.token", in: frame, of: tab)) == token
        else { throw stale }
        return (token, frame)
    }

    /// 요소를 화면에 보이게 하고, 메인 프레임 기준 CSS 좌표를 돌려준다.
    static func locate(_ ref: ElementRef, in tab: Tab) async throws -> (point: CGPoint, spot: Spot) {
        let (_, frame) = try await target(ref, in: tab)
        let spot = try await run(Spot.self, "__wi.locate(n)", ["n": ref.number], in: frame, of: tab)
        var point = try check(spot, frame: ref.frame)
        let inner = point
        if let frame {
            let path = try await run([Int]?.self, "__wi.path()", in: frame, of: tab)
            guard var path else { throw stale }
            while let index = path.popLast() {
                let parent = try await self.frame(at: path, in: tab)
                let outer = try await run(
                    Spot.self, "__wi.throughFrame(i, x, y)", ["i": index, "x": point.x, "y": point.y], in: parent, of: tab)
                point = try check(outer, frame: nil)
            }
        }
        var placed = spot
        placed.box?.x? += point.x - inner.x
        placed.box?.y? += point.y - inner.y
        return (point, placed)
    }

    private static func frame(at path: [Int], in tab: Tab) async throws -> WKFrameInfo? {
        if path.isEmpty { return nil }
        for frame in tab.frames.values where !frame.isMainFrame {
            if let found = try? await run([Int]?.self, "__wi.path()", in: frame, of: tab), found == path { return frame }
        }
        throw stale
    }

    private static func check(_ spot: Spot, frame: Int?) throws -> CGPoint {
        switch spot.error {
        case nil: break
        case "stale_ref": throw stale
        case "covered":
            let by = spot.by.map { failure in
                (failure.n.map { "[\(frame.map { "f\($0)" } ?? "")e\($0)] " } ?? "") + "\(failure.role) \"\(failure.name)\""
            }
            throw ToolError("covered", "다른 요소가 가리고 있습니다: \(by ?? "알 수 없음"). 먼저 닫거나 처리하세요.")
        default: throw ToolError("not_visible", "요소가 화면에 보이지 않습니다. snapshot을 다시 확인하세요.")
        }
        guard let x = spot.x, let y = spot.y else { throw stale }
        return CGPoint(x: x, y: y)
    }

    // MARK: 2단계 도구

    struct Box: Decodable {
        var x: Double?
        var y: Double?
        var width: Double?
        var height: Double?
        var error: String?
        var rect: CGRect? {
            guard let x, let y else { return nil }
            return CGRect(x: x, y: y, width: width ?? 0, height: height ?? 0)
        }
    }

    /// 본문. 글이 거의 없고 프레임이 있으면 프레임의 글도 붙인다.
    static func text(_ tab: Tab) async throws -> String {
        var text = try await run(String.self, "__wi.text()", in: nil, of: tab)
        if text.count < 300 {
            for frame in tab.frames.values where !frame.isMainFrame {
                if let more = try? await run(String.self, "__wi.text()", in: frame, of: tab), more.count > 20 {
                    text += "\n\n[프레임]\n" + more
                }
            }
        }
        return text
    }

    private struct Selection: Decodable { var error: String?; var options: [String]? }

    static func select(_ option: String, _ ref: ElementRef, in tab: Tab, with permit: some InputPermit) async throws {
        guard permit.webView === tab.webView else { throw ToolError("denied", "다른 탭의 허가로는 조작할 수 없습니다.") }
        let (_, frame) = try await target(ref, in: tab)
        let result = try await run(
            Selection.self, "__wi.select(n, option)", ["n": ref.number, "option": option], in: frame, of: tab)
        switch result.error {
        case nil: return
        case "stale_ref": throw stale
        case "not_select": throw ToolError("not_select", "드롭다운이 아닙니다. click으로 열고 항목을 고르세요.")
        case "disabled": throw ToolError("disabled", "지금은 바꿀 수 없는 드롭다운입니다.")
        // 항목 이름은 웹페이지가 정하므로 짧게 자른다.
        default:
            let names = (result.options ?? []).map { "\"\($0.prefix(40))\"" }.joined(separator: ", ")
            throw ToolError("no_option", "그런 항목이 없습니다. 고를 수 있는 항목: \(names)")
        }
    }

    static func scroll(_ ref: ElementRef?, x: Double, y: Double, in tab: Tab) async throws -> (moved: Bool, percent: Int) {
        struct Result: Decodable { var error: String?; var moved: Bool?; var percent: Int? }
        var frame: WKFrameInfo?
        if let ref { frame = try await target(ref, in: tab).frame }
        let result = try await run(
            Result.self, "__wi.scroll(n, x, y)", ["n": ref?.number ?? 0, "x": x, "y": y], in: frame, of: tab)
        if result.error != nil { throw stale }
        return (result.moved == true, result.percent ?? 0)
    }

    static func exists(_ ref: ElementRef, in tab: Tab) async -> Bool {
        guard let (_, frame) = try? await target(ref, in: tab) else { return false }
        let box = try? await run(Box.self, "__wi.rectIfVisible(n)", ["n": ref.number], in: frame, of: tab)
        return box?.rect != nil
    }

    /// 프레임 안 좌표에 더하면 메인 프레임 좌표가 되는 값.
    private static func offset(of frame: WKFrameInfo, in tab: Tab) async throws -> CGPoint {
        guard var path = try await run([Int]?.self, "__wi.path()", in: frame, of: tab) else { throw stale }
        var sum = CGPoint.zero
        while let index = path.popLast() {
            let parent = try await self.frame(at: path, in: tab)
            guard let box = try await run(Box.self, "__wi.frameOrigin(i)", ["i": index], in: parent, of: tab).rect
            else { throw stale }
            sum.x += box.minX
            sum.y += box.minY
        }
        return sum
    }

    static func rect(_ ref: ElementRef, in tab: Tab) async throws -> CGRect {
        let (_, frame) = try await target(ref, in: tab)
        guard let rect = try await run(Box.self, "__wi.rect(n)", ["n": ref.number], in: frame, of: tab).rect
        else { throw stale }
        guard let frame else { return rect }
        let move = try await offset(of: frame, in: tab)
        return rect.offsetBy(dx: move.x, dy: move.y)
    }

    /// 비밀번호와 카드 정보 칸의 위치. 스크린샷에서 가린다.
    static func secretRects(_ tab: Tab) async throws -> [CGRect] {
        var rects = try await run([Box].self, "__wi.secrets()", in: nil, of: tab).compactMap(\.rect)
        for frame in tab.frames.values where !frame.isMainFrame {
            guard let found = try? await run([Box].self, "__wi.secrets()", in: frame, of: tab), !found.isEmpty else { continue }
            let move = try await offset(of: frame, in: tab)
            rects += found.compactMap(\.rect).map { $0.offsetBy(dx: move.x, dy: move.y) }
        }
        return rects
    }

    private struct Hit: Decodable { var frame: Int?; var x: Double?; var y: Double?; var intent: Intent? }

    /// 그 좌표를 누르면 반응할 요소. 프레임 안까지 따라 들어간다.
    static func intent(at point: CGPoint, in tab: Tab) async throws -> Intent {
        var point = point
        return try await follow(tab) { frame in
            let hit = try await run(Hit.self, "__wi.at(x, y)", ["x": point.x, "y": point.y], in: frame, of: tab)
            point = CGPoint(x: hit.x ?? 0, y: hit.y ?? 0)
            return hit
        }
    }

    /// 요소를 누르면 반응할 것. 안쪽에 다른 버튼이 있으면 그 버튼이다.
    static func intent(of ref: ElementRef, in tab: Tab) async throws -> Intent {
        try await intent(at: try await locate(ref, in: tab).point, in: tab)
    }

    /// 키를 받을 요소.
    static func focused(_ tab: Tab) async throws -> Intent {
        try await follow(tab) { try await run(Hit.self, "__wi.focus()", in: $0, of: tab) }
    }

    private static func follow(_ tab: Tab, _ step: (WKFrameInfo?) async throws -> Hit) async throws -> Intent {
        var path: [Int] = []
        while path.count < 8 {
            let frame = try await self.frame(at: path, in: tab)
            let hit = try await step(frame)
            if var intent = hit.intent {
                intent.host = frame?.securityOrigin.host
                return intent
            }
            guard let index = hit.frame, index >= 0 else { break }
            path.append(index)
        }
        throw ToolError("unreachable", "이 프레임 안의 요소를 확인할 수 없어 조작하지 않았습니다. 사용자에게 알리세요.")
    }

    /// 요소가 든 문서의 도메인.
    static func host(of ref: ElementRef, in tab: Tab) async throws -> String {
        let (_, frame) = try await target(ref, in: tab)
        return frame?.securityOrigin.host ?? tab.webView.url?.host() ?? ""
    }

    static func hasFocus(_ ref: ElementRef, in tab: Tab) async throws -> Bool {
        let (_, frame) = try await target(ref, in: tab)
        return try await run(Bool.self, "__wi.hasFocus(n)", ["n": ref.number], in: frame, of: tab)
    }

    /// 화면이 잠시 변하지 않을 때까지 기다린 뒤 읽는다. 끝까지 변하면 `settled`가 false다.
    static func settle(_ tab: Tab, timeout: Double) async throws -> (snapshot: Snapshot, settled: Bool) {
        let clock = ContinuousClock()
        let start = clock.now
        var last: Snapshot?
        var stableSince = start
        while clock.now - start < .seconds(timeout) {
            if let error = tab.loadError { throw ToolError("load_failed", error) }
            if let current = try? await snapshot(tab) {
                if current.mainToken != last?.mainToken || current.lines != last?.lines {
                    last = current
                    stableSince = clock.now
                }
                // 광고처럼 끝나지 않는 로딩이 있으므로, 로딩 중이어도 오래 변화가 없으면 끝난 것으로 본다.
                let quiet = clock.now - stableSince
                if quiet >= .milliseconds(tab.webView.isLoading ? 1500 : 450) { return (current, true) }
            }
            try await Task.sleep(for: .milliseconds(150))
        }
        guard let last else { throw ToolError("timeout", "페이지를 읽지 못했습니다.") }
        return (last, false)
    }
}
