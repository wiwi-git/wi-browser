import AppKit

/// 웹뷰 위에 그리는 AI의 커서. 페이지 밖에 있어 페이지가 알 수 없고, 이벤트는 모두 통과시킨다.
@MainActor
final class AICursor: NSView {
    private let arrow = CAShapeLayer()
    private let name = CATextLayer()
    private let frameBox = CAShapeLayer()
    private var hiding: Task<Void, Never>?
    private(set) var point: CGPoint?

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    init(session: Session) {
        super.init(frame: .zero)
        wantsLayer = true
        autoresizingMask = [.width, .height]
        let color = session.nsColor.cgColor
        let path = CGMutablePath()
        path.addLines(between: [(0, 0), (0, 17), (4.5, 13), (8, 20), (11, 18.6), (7.6, 11.8), (13, 11.4)].map { CGPoint(x: $0.0, y: $0.1) })
        path.closeSubpath()
        arrow.path = path
        arrow.fillColor = color
        arrow.strokeColor = .white
        arrow.lineWidth = 1.5
        arrow.shadowOpacity = 0.35
        arrow.shadowRadius = 2
        arrow.shadowOffset = .zero
        name.string = session.label
        name.fontSize = 11
        name.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        name.foregroundColor = .white
        name.backgroundColor = color
        name.cornerRadius = 4
        name.alignmentMode = .center
        name.contentsScale = 2
        let width = (session.label as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold)]).width
        name.frame = CGRect(x: 14, y: 16, width: width + 12, height: 16)
        arrow.addSublayer(name)
        frameBox.fillColor = session.nsColor.withAlphaComponent(0.12).cgColor
        frameBox.strokeColor = color
        frameBox.lineWidth = 2
        for part in [frameBox, arrow] {
            part.opacity = 0
            layer?.addSublayer(part)
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// 누를 곳으로 옮긴다. 사용자가 보고 있을 때만 움직임이 끝나기를 기다린다.
    func move(to target: CGPoint, box: CGRect?, watched: Bool) async {
        hiding?.cancel()
        CATransaction.begin()
        CATransaction.setAnimationDuration(watched && point != nil ? 0.25 : 0)
        arrow.position = target
        arrow.opacity = 1
        CATransaction.commit()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frameBox.path = box.map { CGPath(roundedRect: $0.insetBy(dx: -3, dy: -3), cornerWidth: 5, cornerHeight: 5, transform: nil) }
        frameBox.opacity = box == nil ? 0 : 1
        CATransaction.commit()
        point = target
        if watched { try? await Task.sleep(for: .milliseconds(280)) }
        hiding = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            if Task.isCancelled { return }
            self?.frameBox.opacity = 0
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { self?.arrow.opacity = 0.35 }
        }
    }
}
