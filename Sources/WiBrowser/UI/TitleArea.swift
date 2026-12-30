import AppKit
import SwiftUI

/// 상단 바의 빈 곳. 맥의 제목 막대처럼 끌면 창이 움직이고, 두 번 누르면 창이 커진다.
struct TitleArea: NSViewRepresentable {
    func makeNSView(context: Context) -> TitleAreaView { TitleAreaView() }
    func updateNSView(_ view: TitleAreaView, context: Context) {}
}

final class TitleAreaView: NSView {
    /// 시스템 설정 > 데스크탑 및 Dock의 "윈도우 제목 막대를 이중 클릭하여". 고른 적이 없으면 값이 없다.
    var doubleClickAction = { UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") }

    // 여기서 직접 다룬다. 시스템에도 맡기면 두 번 커졌다 돌아온다.
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 1 { window?.performDrag(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        guard event.clickCount == 2 else { return }
        switch doubleClickAction() {
        case "None": break
        case "Minimize": window?.performMiniaturize(nil)
        default: window?.performZoom(nil)
        }
    }
}
