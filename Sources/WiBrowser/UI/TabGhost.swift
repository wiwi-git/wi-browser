import SwiftUI

/// 탭을 창 밖으로 끄는 동안 마우스를 따라다니며, 놓으면 어떻게 되는지 보인다.
@MainActor
final class TabGhost {
    private var panel: NSPanel?

    func follow(_ place: NSPoint, _ tab: Tab, _ info: String) {
        let panel = panel ?? make()
        self.panel = panel
        let host = NSHostingView(rootView: Label(title: tab.label, info: info))
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        panel.setFrameOrigin(NSPoint(x: place.x + 12, y: place.y - host.fittingSize.height - 12))
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
    }

    private func make() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.level = .floating
        return panel
    }

    private struct Label: View {
        let title: String
        let info: String
        var body: some View {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(1).truncationMode(.tail)
                Text(info).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 240, alignment: .leading).fixedSize(horizontal: true, vertical: true)
            .padding(.horizontal, 12).padding(.vertical, 8).background(.regularMaterial, in: .rect(cornerRadius: 8))
        }
    }
}
