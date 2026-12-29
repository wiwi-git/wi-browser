import Foundation
import WiProtocol

enum DragTool: Tool {
    static let name = "drag"

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        let tab = try call.tab()
        let from = try End(call, ref: "ref", x: "x", y: "y"), to = try End(call, ref: "to_ref", x: "to_x", y: "to_y")
        for end in [from, to] { if case .point(let point) = end { try call.checkPoint(point, in: tab) } }
        let (start, name) = try await place(from, to, in: tab).start
        call.note(name.isEmpty ? "" : "\"\(name)\"")
        _ = try await call.authorize(tab, .hover) { try await PageReader.intent(at: start, in: tab.page) }
        let permit = try await call.authorize(tab, .drop) {
            try await PageReader.intent(at: try await place(from, to, in: tab).end, in: tab.page)
        }
        return try await call.act(on: tab) {
            let first = try await place(from, to, in: tab).start.point
            await call.pointCursor(in: tab, at: first, box: nil)
            try Task.checkCancellation()
            // 마우스가 떠난 메뉴가 접히면 요소가 밀리므로, 옮긴 뒤에 자리를 다시 찾는다.
            try await InputDriver.settle(at: first, with: permit)
            let (start, end) = try await place(from, to, in: tab)
            async let cursor: Void = call.pointCursor(in: tab, at: end, box: nil)
            try await InputDriver.drag(from: start.point, to: end, with: permit)
            await cursor
        }
    }

    private enum End {
        case ref(ElementRef), point(CGPoint)

        @MainActor
        init(_ call: ToolCall, ref: String, x: String, y: String) throws {
            if let found = try call.optionalRef(ref) {
                self = .ref(found)
            } else if let x = call.arguments.number(x), let y = call.arguments.number(y) {
                self = .point(CGPoint(x: x, y: y))
            } else {
                throw ToolError("bad_arguments", "\(ref) 또는 \(x)와 \(y)가 필요합니다.")
            }
        }

        @MainActor
        func find(in tab: Tab) async throws -> (point: CGPoint, name: String) {
            switch self {
            case .point(let point): return (point, "")
            case .ref(let ref):
                let (point, spot) = try await PageReader.locate(ref, in: tab.page)
                return (point, spot.name ?? "")
            }
        }
    }

    /// 한쪽을 찾느라 스크롤하면 다른 쪽이 움직이므로, 둘 다 제자리에 있을 때의 좌표를 쓴다.
    private static func place(
        _ from: End, _ to: End, in tab: Tab
    ) async throws -> (start: (point: CGPoint, name: String), end: CGPoint) {
        _ = try await from.find(in: tab)
        _ = try await to.find(in: tab)
        let start = try await from.find(in: tab), end = try await to.find(in: tab).point
        guard try await from.find(in: tab).point == start.point, try await to.find(in: tab).point == end else {
            throw ToolError("not_visible", "끌 곳과 놓을 곳이 한 화면에 보이지 않습니다. scroll로 둘 다 보이게 하세요.")
        }
        return (start, end)
    }
}
