import AppKit
import SwiftUI

/// 영상을 전체 화면으로 볼 때의 자막. 전체 화면은 다른 창이라 브라우저 창의 자막을 가린다.
@MainActor
final class CaptionPanel {
    let panel: NSPanel
    private let host: NSHostingView<AnyView>

    init(captions: LiveCaptions, hints: Hints) {
        // 누르거나 떠도 앱이 앞으로 나오지 않고, 영상의 키 입력을 빼앗지 않는다.
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.becomesKeyOnlyIfNeeded = true
        host = NSHostingView(rootView: AnyView(CaptionBar(captions: captions).environment(hints).frame(maxHeight: .infinity, alignment: .bottom)))
        host.sizingOptions = []
        panel.contentView = host
    }

    /// 가장 큰 글자도 다 들어가는 높이. 빈 곳은 투명해서 누르면 영상이 받는다.
    /// 화면 아래쪽 가운데. 영상의 조작 막대를 덮지 않게 조금 띄운다.
    static func frame(in screen: NSRect) -> NSRect {
        let width = min(800, screen.width - 40), height = min(520, screen.height * 0.65)
        return NSRect(x: screen.midX - width / 2, y: screen.minY + 70, width: width, height: height)
    }

    func show(on screen: NSScreen?) {
        guard let screen = screen ?? .main else { return }
        panel.setFrame(Self.frame(in: screen.frame), display: true)
        panel.orderFrontRegardless()
    }
    func hide() { panel.orderOut(nil) }
}
