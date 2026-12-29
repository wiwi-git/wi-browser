import AppKit
import WebKit

/// 웹페이지의 오른쪽 클릭 메뉴에 "고른 글 번역"을 더한 웹뷰.
class UserMenuWebView: WKWebView {
    var onTranslate: ((String) -> Void)?

    override init(frame: CGRect, configuration: WKWebViewConfiguration) { super.init(frame: frame, configuration: configuration) }
    required init?(coder: NSCoder) { fatalError() }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        // 고른 글이 있을 때만 WebKit이 복사를 넣는다.
        guard onTranslate != nil, let copy = menu.items.firstIndex(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierCopy" }) else { return }
        let item = NSMenuItem(title: "고른 글 번역", action: #selector(translateSelection), keyEquivalent: "")
        item.target = self
        menu.insertItem(item, at: copy + 1)
    }

    @objc private func translateSelection() { if let text = selectedText { onTranslate?(text) } }

    /// 프레임 안에서 고른 글도 읽는다. 사용자의 클립보드는 건드리지 않는다.
    var selectedText: String? {
        // macOS의 서비스 메뉴가 고른 글을 받아 가는 통로다. WebKit은 글을 이 옛 이름으로만 넘긴다.
        let type = NSPasteboard.PasteboardType("NSStringPboardType")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        guard let source = validRequestor(forSendType: type, returnType: nil) as? NSObject,
            (source as AnyObject).writeSelection?(to: board, types: [type]) == true
        else { return nil }
        let text = board.string(forType: type)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }
}
