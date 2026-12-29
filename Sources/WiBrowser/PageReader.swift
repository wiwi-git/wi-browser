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
        return (point, spot)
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
