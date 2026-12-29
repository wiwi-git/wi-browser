import AppKit
import WebKit

/// 0단계의 최소 창: 탭 버튼, 주소창, 웹페이지.
@MainActor
final class BrowserWindow: NSObject, NSTextFieldDelegate {
    let window: NSWindow
    private let store: TabStore
    private let tabBar = NSStackView()
    private let address = NSTextField()

    init(store: TabStore) {
        self.store = store
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = "wi-browser"
        window.isReleasedWhenClosed = false
        window.center()

        address.placeholderString = "주소 입력"
        address.target = self
        address.action = #selector(go)
        address.cell?.sendsActionOnEndEditing = false
        let bar = NSStackView(views: [
            button("chevron.left", "뒤로", #selector(back)), button("chevron.right", "앞으로", #selector(forward)),
            button("arrow.clockwise", "새로고침", #selector(reload)), address,
            button("plus", "새 탭", #selector(newTab)),
        ])
        tabBar.spacing = 6
        tabBar.setClippingResistancePriority(.defaultLow, for: .horizontal)
        let root = NSStackView(views: [tabBar, bar, store.container])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 6
        root.edgeInsets = NSEdgeInsets(top: 8, left: 0, bottom: 0, right: 0)
        window.contentView = root
        for view in [bar, store.container] { view.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true }
        bar.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        tabBar.edgeInsets = bar.edgeInsets
        store.container.setContentHuggingPriority(.defaultLow, for: .vertical)
        store.onChange = { [weak self] in self?.refresh() }
    }

    private func button(_ symbol: String, _ label: String, _ action: Selector) -> NSButton {
        NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label)!, target: self, action: action)
    }

    private func refresh() {
        tabBar.setViews(
            store.tabs.map { tab in
                let button = NSButton(title: tab.label, target: self, action: #selector(pick(_:)))
                button.tag = tab.id
                button.setButtonType(.pushOnPushOff)
                button.state = tab === store.selected ? .on : .off
                return button
            }, in: .leading)
        if address.currentEditor() == nil { address.stringValue = store.selected?.webView.url?.absoluteString ?? "" }
    }

    @objc private func pick(_ sender: NSButton) {
        if let tab = store.tabs.first(where: { $0.id == sender.tag }) { store.select(tab) }
    }
    @objc private func go() {
        guard let url = try? PolicyGate.checkedURL(address.stringValue) else { return NSSound.beep() }
        store.selected?.webView.load(URLRequest(url: url))
        window.makeFirstResponder(store.selected?.webView)
    }
    @objc private func back() { store.selected?.webView.goBack() }
    @objc private func forward() { store.selected?.webView.goForward() }
    @objc private func reload() { store.selected?.webView.reload() }
    @objc private func newTab() {
        store.open(nil, owner: nil, select: true)
        window.makeFirstResponder(address)
    }
}
