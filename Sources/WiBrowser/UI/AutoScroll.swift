import AppKit
import WebKit

/// 휠 버튼을 누르면 마우스를 옮긴 쪽으로 페이지가 움직인다. 다시 누르거나 아무 키나 치면 끝난다. 누른 채 옮겼으면 놓을 때 끝난다.
/// 맥의 WebKit에는 없어서, 누른 자리에 휠 입력을 이어서 보낸다.
@MainActor
final class AutoScroll {
    /// 이만큼은 움직여도 멈춰 있는다.
    private static let still = 12.0
    /// 시험에서 바꾼다.
    var pointer: () -> NSPoint = { NSEvent.mouseLocation }
    private var timer: Timer?
    private weak var webView: WKWebView?
    private var origin = NSPoint.zero
    private var mark: NSView?
    /// 멈추려고 누른 버튼을 놓는 것도 페이지에 보내지 않는다.
    private var ignoresUp = false
    private var turn = 0
    var isOn: Bool { timer != nil }

    /// 페이지에 보내지 않을 입력이면 true.
    func handle(_ event: NSEvent, over webView: WKWebView?, while isValid: @escaping @MainActor () -> Bool) -> Bool {
        let isMiddle = event.buttonNumber(is: 2)
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            ignoresUp = isOn
            turn += 1
            if isOn {
                stop()
                return true
            }
            guard isMiddle, let webView else { return false }
            origin = pointer()
            Task { [turn, point = event.locationInWindow] in
                guard await canScroll(webView, at: point), turn == self.turn, isValid() else { return }
                begin(webView, at: point, while: isValid)
            }
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            if ignoresUp {
                ignoresUp = false
                return true
            }
            // 누른 채 옮겼다가 놓았다. 아직 켜지기 전이어도 켜지지 않게 한다.
            if isMiddle, distance != .zero { cancel() }
        case .keyDown:
            turn += 1
            guard isOn else { return false }
            stop()
            return event.keyCode == 53
        case .scrollWheel:
            // 트랙패드로 튕긴 뒤 남은 움직임이나, 손가락만 얹은 것은 빼고 본다.
            if isOn, event.momentumPhase.isEmpty, event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 { stop() }
        default: break
        }
        return false
    }

    /// 켜려고 기다리던 것까지 그만둔다.
    func cancel() {
        turn += 1
        stop()
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        mark?.removeFromSuperview()
        mark = nil
    }

    private func begin(_ webView: WKWebView, at point: NSPoint, while isValid: @escaping @MainActor () -> Bool) {
        self.webView = webView
        let mark = Mark(frame: NSRect(x: 0, y: 0, width: 28, height: 28)), center = webView.convert(point, from: nil)
        mark.setFrameOrigin(NSPoint(x: center.x - 14, y: center.y - 14))
        webView.addSubview(mark)
        self.mark = mark
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if isValid(), self.webView?.window != nil { self.scroll(at: point) } else { self.stop() }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// 처음 누른 자리에서 얼마나 벗어났는지. 가까우면 0이다.
    private var distance: CGSize {
        let now = pointer()
        func beyond(_ value: Double) -> Double { abs(value) <= Self.still ? 0 : value - (value > 0 ? Self.still : -Self.still) }
        return CGSize(width: beyond(now.x - origin.x), height: beyond(now.y - origin.y))
    }

    /// 멀리 옮길수록 빨라진다.
    private func scroll(at point: NSPoint) {
        func speed(_ distance: Double) -> Int32 {
            guard distance != 0 else { return 0 }
            let speed = Int32(min(max(pow(abs(distance), 1.2) * 0.06, 1), 200))
            return distance > 0 ? speed : -speed
        }
        let distance = distance
        guard distance != .zero, let webView, let screen = NSScreen.screens.first,
            let wheel = CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: speed(distance.height), wheel2: -speed(distance.width), wheel3: 0)
        else { return }
        // 창이 정해지지 않은 입력은 화면의 자리를 창의 자리로 읽는다. 그래서 창의 자리를 화면의 자리인 것처럼 적는다.
        wheel.location = CGPoint(x: point.x, y: screen.frame.height - point.y)
        if let event = NSEvent(cgEvent: wheel) { webView.scrollWheel(with: event) }
    }

    /// 링크나 입력칸이 아니고, 그 자리에 움직일 것이 있는지.
    private func canScroll(_ webView: WKWebView, at point: NSPoint) async -> Bool {
        var place = webView.convert(point, from: nil)
        if !webView.isFlipped { place.y = webView.bounds.height - place.y }
        let zoom = webView.pageZoom * webView.magnification
        let answer = try? await webView.callAsyncJavaScript(
            Self.script, arguments: ["x": place.x / zoom, "y": place.y / zoom], in: nil, contentWorld: Self.world)
        return answer as? Bool == true
    }

    private static let world = WKContentWorld.world(name: "wi-auto-scroll")
    private static let script = """
        // 두 손가락으로 확대해 옮겨 본 만큼 더한다.
        x += visualViewport.offsetLeft;
        y += visualViewport.offsetTop;
        let node = document.elementFromPoint(x, y);
        while (node?.shadowRoot) {
            const inner = node.shadowRoot.elementFromPoint(x, y);
            if (!inner || inner === node) break;
            node = inner;
        }
        // 프레임 안은 볼 수 없다. 움직일 것이 없으면 휠 입력이 아무 일도 하지 않는다.
        if (node?.localName === 'iframe') return true;
        // 지도나 그림 도구처럼 끌어서 옮기는 곳은 페이지가 휠 버튼을 직접 쓴다.
        if (node && /grab|move|all-scroll/.test(getComputedStyle(node).cursor)) return false;
        const { documentElement: root, body, scrollingElement: main } = document;
        const rootStyle = getComputedStyle(root), bodyScrolls = body && (rootStyle.overflowY !== 'visible' || rootStyle.overflowX !== 'visible');
        for (; node; node = node.parentElement ?? node.getRootNode().host) {
            if (node.matches('a[href], area[href], button, input, select, textarea')) return false;
            // html에 overflow가 없으면 body의 것은 창 전체에 쓰인다.
            if (node === root || node === body && !bodyScrolls) continue;
            const style = getComputedStyle(node);
            if (/auto|scroll/.test(style.overflowY) && node.scrollHeight > node.clientHeight) return true;
            if (/auto|scroll/.test(style.overflowX) && node.scrollWidth > node.clientWidth) return true;
        }
        const page = bodyScrolls || !body ? rootStyle : getComputedStyle(body), stuck = /hidden|clip/;
        return !!main && (main.scrollHeight > main.clientHeight && !stuck.test(page.overflowY)
            || main.scrollWidth > main.clientWidth && !stuck.test(page.overflowX));
        """

    /// 처음 누른 자리의 표시. 누르는 것은 그대로 통과시킨다.
    private final class Mark: NSImageView {
        override init(frame: NSRect) {
            super.init(frame: frame)
            image = NSImage(systemSymbolName: "arrow.up.and.down.circle.fill", accessibilityDescription: nil)
            symbolConfiguration = .init(pointSize: 24, weight: .regular).applying(.init(paletteColors: [.white, .black.withAlphaComponent(0.6)]))
            setAccessibilityElement(false)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

private extension NSEvent {
    /// 마우스가 아닌 입력에 `buttonNumber`를 물으면 오류가 난다.
    func buttonNumber(is number: Int) -> Bool { (type == .otherMouseDown || type == .otherMouseUp) && buttonNumber == number }
}
