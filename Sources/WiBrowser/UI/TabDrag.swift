import SwiftUI

/// 끌고 있는 탭.
struct TabDrag {
    let tab: Tab
    /// 끌기 시작할 때 탭 줄이 넘어가 있던 만큼. 끄는 동안 휠로 넘겨도 마우스를 따라가게 한다.
    let scrolled: Double
    var moved = 0.0
    var isOutside = false
    func distance(_ now: Double) -> Double { moved + now - scrolled }
}

enum TabDragStep {
    case began(Tab)
    /// 누른 곳에서 옆으로 움직인 거리와, 화면에서의 자리.
    case moved(Double, NSPoint)
    case ended(NSPoint)
    /// 놓은 것을 알 수 없다. 메뉴가 뜨면 놓는 이벤트가 오지 않는다.
    case cancelled
}

/// 탭이 놓인 자리를 알려 준다. 누르기는 그대로 SwiftUI가 받는다.
struct TabGrip: NSViewRepresentable {
    let tab: Tab
    func makeNSView(context: Context) -> TabGripView { TabGripView() }
    func updateNSView(_ view: TabGripView, context: Context) { view.tab = tab }
}

final class TabGripView: NSView {
    fileprivate(set) weak var tab: Tab?
}

/// 탭 줄의 휠과 탭 끌기. 이벤트를 창보다 먼저 보므로 창이 뒤에 있어도 바로 끌 수 있다.
struct StripInput: NSViewRepresentable {
    let onDrag: (TabDragStep) -> Void
    func makeNSView(context: Context) -> StripInputView { StripInputView() }
    func updateNSView(_ view: StripInputView, context: Context) { view.onDrag = onDrag }
}

final class StripInputView: NSView {
    /// 이만큼 움직여야 끄는 것으로 본다. 누르다 손이 떨린 것은 누르기로 둔다.
    private static let slack = 6.0
    private var monitor: Any?
    fileprivate var onDrag: (TabDragStep) -> Void = { _ in }
    private var pressed: (tab: Tab, place: NSPoint)?
    private var isDragging = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor) }
        cancel()
        monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self, event.window === window else { return event }
            guard event.type == .scrollWheel else { return drag(event) }
            guard event.scrollingDeltaX == 0, event.scrollingDeltaY != 0 else { return event }
            return scroll(at: event.locationInWindow, by: event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 30)) ? nil : event
        }
    }

    private func cancel() {
        pressed = nil
        guard isDragging else { return }
        isDragging = false
        onDrag(.cancelled)
    }

    private func drag(_ event: NSEvent) -> NSEvent? {
        let place = event.locationInWindow
        switch event.type {
        case .leftMouseDown:
            // 아직 밀려난 채로 보이는 탭을 누른 것이라, 이번 누름은 제자리로 돌리는 데만 쓴다.
            if isDragging {
                cancel()
                return nil
            }
            // ⌃를 누른 클릭은 메뉴를 연다.
            pressed = event.modifierFlags.contains(.control) ? nil : tab(at: place).map { ($0, place) }
            return event
        case .leftMouseDragged:
            guard let pressed else { return event }
            if !isDragging {
                guard hypot(place.x - pressed.place.x, place.y - pressed.place.y) >= Self.slack else { return event }
                isDragging = true
                onDrag(.began(pressed.tab))
            }
            onDrag(.moved(place.x - pressed.place.x, event.window?.convertPoint(toScreen: place) ?? .zero))
            return nil
        default:
            defer { pressed = nil }
            guard isDragging else { return event }
            isDragging = false
            onDrag(.ended(event.window?.convertPoint(toScreen: place) ?? .zero))
            // 놓은 자리의 닫기 버튼이 눌리지 않게, 창 밖에서 놓은 것으로 전한다.
            return NSEvent.mouseEvent(
                with: .leftMouseUp, location: NSPoint(x: -10_000, y: -10_000), modifierFlags: event.modifierFlags, timestamp: event.timestamp,
                windowNumber: event.windowNumber, context: nil, eventNumber: event.eventNumber, clickCount: event.clickCount, pressure: 0)
        }
    }

    /// 끌 수 있는 탭. 시트가 떠 있거나 AI의 탭이면 없다.
    private func tab(at place: NSPoint) -> Tab? {
        guard window?.attachedSheet == nil, let list = enclosingScrollView, list.bounds.contains(list.convert(place, from: nil)), let content = list.documentView else { return nil }
        func grips(_ view: NSView) -> [TabGripView] { ((view as? TabGripView).map { [$0] } ?? []) + view.subviews.flatMap(grips) }
        let tab = grips(content).first { $0.bounds.contains($0.convert(place, from: nil)) }?.tab
        return tab?.rules.belongsToUser == true ? tab : nil
    }

    /// 세로로만 도는 휠로도 탭 줄을 넘긴다. 맥은 가로 스크롤에 ⇧를 누르게 한다. 탭 줄 위에서 돌린 것이 아니면 아무것도 하지 않고 false를 준다.
    func scroll(at place: NSPoint, by step: Double) -> Bool {
        guard let list = enclosingScrollView, let content = list.documentView, list.bounds.contains(list.convert(place, from: nil)) else { return false }
        let clip = list.contentView, last = max(content.frame.width - clip.bounds.width, 0)
        clip.scroll(to: NSPoint(x: min(max(clip.bounds.minX - step, 0), last), y: clip.bounds.minY))
        list.reflectScrolledClipView(clip)
        return true
    }
}
