import Foundation
import WiProtocol

enum DragTool: Tool {
    static let name = "drag"

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        let tab = try call.tab()
        let from = try End(call, ref: "ref", x: "x", y: "y"), to = try End(call, ref: "to_ref", x: "to_x", y: "to_y")
        for end in [from, to] { if case .point(let point) = end { try call.checkPoint(point, in: tab) } }
        call.note(try await from.find(in: tab).name.map { "\"\($0)\"" } ?? "")
        func points() async throws -> (points: [CGPoint], box: CGRect?) { (try await place(from, to, in: tab), nil) }
        let permit = try await call.gate.authorize(call.session, tab, .drag) {
            let targets = try await PageReader.intents(at: try await points().points, in: tab.page)
            // 누르면 맥의 메뉴가 떠서 앱이 멈춘다.
            if targets[0].tag == "select" { throw ToolError("use_select", "드롭다운은 끌 수 없습니다. select로 고르세요.") }
            return targets
        }
        return try await call.act(on: tab) {
            let (ends, permit) = try await call.aim(with: permit, at: points)
            async let cursor: Void = call.pointCursor(in: tab, at: ends[1], box: nil)
            try await InputDriver.drag(from: ends[0], to: ends[1], with: permit) {
                guard let place = try? await PageReader.intent(at: ends[1], dragging: permit.dragged, in: tab.page) else { return false }
                return permit.coversDrop(on: place)
            }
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
        func find(in tab: Tab) async throws -> (point: CGPoint, name: String?) {
            switch self {
            case .point(let point): return (point, nil)
            case .ref(let ref):
                let (point, spot) = try await PageReader.locate(ref, in: tab.page)
                return (point, spot.name)
            }
        }
    }

    /// 마우스를 올리면 살짝 떠오르는 카드가 있어 조금은 봐준다.
    private static func isNear(_ a: CGPoint, _ b: CGPoint, _ distance: Double = 3) -> Bool { hypot(a.x - b.x, a.y - b.y) < distance }

    /// 한쪽을 찾느라 스크롤하면 다른 쪽이 움직이므로, 둘 다 제자리에 있을 때의 좌표를 쓴다.
    private static func place(_ from: End, _ to: End, in tab: Tab) async throws -> [CGPoint] {
        _ = try await from.find(in: tab)
        _ = try await to.find(in: tab)
        let start = try await from.find(in: tab).point, end = try await to.find(in: tab).point
        guard isNear(try await from.find(in: tab).point, start), isNear(try await to.find(in: tab).point, end) else {
            throw ToolError("not_visible", "끌 곳과 놓을 곳이 한 화면에 보이지 않습니다. scroll로 둘 다 보이게 하세요.")
        }
        // 제자리에서 눌렀다 떼면 끌기가 아니라 클릭이다.
        guard !isNear(start, end, 6) else {
            throw ToolError("bad_arguments", "끌 곳과 놓을 곳이 같습니다. 누르려면 click을 쓰세요.")
        }
        return [start, end]
    }
}
