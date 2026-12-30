import AppKit
import WebKit

/// 탭의 웹뷰를 모두 담는다. 보이는 탭은 하나나 둘이고, 나머지는 그 뒤에 겹쳐 둔다.
final class PaneContainer: NSView {
    static let dividerWidth = 7.0

    /// 왼쪽부터 보일 웹뷰. 하나면 전체를 차지한다.
    private var panes: [NSView] = []
    private var ratio = 0.5
    private let divider = PaneDivider()

    /// 왼쪽 창이 차지하는 너비와, 창마다의 자리. 위에 덮는 화면도 같은 자리를 쓴다.
    static func frames(count: Int, ratio: Double, in size: CGSize) -> [CGRect] {
        guard count == 2 else { return [CGRect(origin: .zero, size: size)] }
        let left = ((size.width - dividerWidth) * ratio).rounded()
        let right = max(size.width - dividerWidth - left, 0)
        return [
            CGRect(x: 0, y: 0, width: left, height: size.height),
            CGRect(x: left + dividerWidth, y: 0, width: right, height: size.height),
        ]
    }

    /// 뒤에 둘 것부터 앞에 둘 것까지 모두 받는다.
    func arrange(behind: [NSView], panes: [NSView], ratio: Double, onDrag: @escaping (Double) -> Void) {
        self.panes = panes
        self.ratio = ratio
        divider.onDrag = onDrag
        divider.ratio = ratio
        let order = behind + panes + (panes.count == 2 ? [divider] : [])
        // 같은 차례면 건드리지 않는다. 누르고 있는 웹뷰를 옮기면 입력을 놓친다.
        if subviews != order { subviews = order }
        place()
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        place()
    }

    private func place() {
        let frames = Self.frames(count: panes.count, ratio: ratio, in: bounds.size)
        // 전체 화면 영상처럼 다른 창으로 옮겨 간 것은 건드리지 않는다.
        for view in subviews where view is WKWebView && !panes.contains(view) { view.frame = bounds }
        for (view, frame) in zip(panes, frames) where view.superview === self { view.frame = frame }
        if panes.count == 2 {
            divider.frame = CGRect(x: frames[0].maxX, y: 0, width: Self.dividerWidth, height: bounds.height)
        }
    }
}

/// 두 화면 사이의 막대. 끌어서 너비를 바꾸고, 두 번 누르면 반으로 나눈다.
final class PaneDivider: NSView {
    var onDrag: (Double) -> Void = { _ in }
    var ratio = 0.5

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x: bounds.midX - 0.5, y: 0, width: 1, height: bounds.height).fill()
        NSColor.tertiaryLabelColor.setFill()
        NSBezierPath(roundedRect: NSRect(x: bounds.midX - 1.5, y: bounds.midY - 18, width: 3, height: 36), xRadius: 1.5, yRadius: 1.5).fill()
    }

    override func mouseDown(with event: NSEvent) { if event.clickCount == 2 { onDrag(0.5) } }
    override func mouseDragged(with event: NSEvent) {
        guard let area = superview, area.bounds.width > 0 else { return }
        onDrag(area.convert(event.locationInWindow, from: nil).x / area.bounds.width)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .splitter }
    override func accessibilityLabel() -> String? { "화면을 나누는 막대" }
    override func accessibilityValue() -> Any? { "왼쪽 \(Int((ratio * 100).rounded()))퍼센트" }
    override func accessibilityPerformIncrement() -> Bool { nudge(0.05) }
    override func accessibilityPerformDecrement() -> Bool { nudge(-0.05) }
    private func nudge(_ step: Double) -> Bool {
        onDrag(ratio + step)
        return true
    }
}
