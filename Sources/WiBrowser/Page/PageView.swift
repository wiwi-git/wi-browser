import AppKit
import WebKit

/// AI 탭의 웹뷰. AI가 조작할 때 맥의 메뉴와 끌기가 사용자의 마우스를 붙잡지 않게 한다. 사용자의 조작은 그대로 둔다.
final class PageView: UserMenuWebView {
    private var blocksMenu = false
    /// 마지막으로 왼쪽 단추를 누른 것이 AI인지.
    private var isPressedByAI = false
    private var capturesDrag = false
    private var capturedDrag: NSPasteboard?

    override init(frame: CGRect, configuration: WKWebViewConfiguration) {
        super.init(frame: frame, configuration: configuration)
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: 오른쪽 클릭

    /// AI의 오른쪽 클릭. 페이지는 `contextmenu`를 받지만 맥의 메뉴는 뜨지 않는다. 뜨면 닫힐 때까지 앱이 멈춘다.
    func pressRightForAI(_ event: NSEvent) {
        blocksMenu = true
        super.rightMouseDown(with: event)
    }

    // 메뉴는 늦게 뜰 수 있어 시간이 아니라, 마지막으로 누른 것이 누구인지로 가른다.
    override func rightMouseDown(with event: NSEvent) {
        blocksMenu = false
        super.rightMouseDown(with: event)
    }

    func pressLeftForAI(_ event: NSEvent) {
        isPressedByAI = true
        super.mouseDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        isPressedByAI = false
        if event.modifierFlags.contains(.control) { blocksMenu = false }
        super.mouseDown(with: event)
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        if blocksMenu { menu.removeAllItems() }
        super.willOpenMenu(menu, with: event)
    }

    // MARK: 끌기

    /// 맥의 끌기를 가로챌 수 있는지. 못 하면 AI의 끌기가 사용자의 마우스에 붙으므로 끌지 않는다.
    static var canCaptureDrags: Bool { interceptsDrags }

    /// 이 안에서 페이지가 시작한 끌기는 맥에 넘기지 않고, 끌고 있는 내용만 받아 둔다.
    func capturingDrag(_ body: () async throws -> Void) async rethrows {
        capturesDrag = true
        capturedDrag = nil
        defer {
            capturesDrag = false
            capturedDrag = nil
        }
        try await body()
    }

    var hasCapturedDrag: Bool { capturedDrag != nil }

    /// 받아 둔 끌기를 `path`를 따라 옮겨 놓는다. 페이지가 시작한 끌기가 없으면 false.
    func dropCaptured(along path: [CGPoint], mayDrop: @MainActor () async -> Bool) async -> Bool {
        guard let pasteboard = capturedDrag, let window, let last = path.last else { return false }
        let drag = DragInfo(pasteboard: pasteboard, window: window, source: self)
        var isInside = false
        var operation: NSDragOperation = []
        // 마지막 자리에서는 페이지의 대답이 돌아올 때까지 몇 번 더 알린다.
        for point in path + Array(repeating: last, count: 6) {
            drag.draggingLocation = convert(point, to: nil)
            operation = isInside ? draggingUpdated(drag) : draggingEntered(drag)
            isInside = true
            try? await Task.sleep(for: .milliseconds(25))
        }
        let isAllowed = await mayDrop(), accepted = !operation.isEmpty && isAllowed
        if accepted, prepareForDragOperation(drag) { _ = performDragOperation(drag) } else { draggingExited(drag) }
        try? await Task.sleep(for: .milliseconds(100))
        endDrag(at: window.convertPoint(toScreen: drag.draggingLocation), accepted ? operation : [])
        return true
    }

    /// 끌기가 끝났다고 알려 페이지가 `dragend`를 받게 한다.
    private func endDrag(at point: NSPoint, _ operation: NSDragOperation) {
        let selector = NSSelectorFromString("draggedImage:endedAt:operation:")
        guard responds(to: selector) else { return }
        typealias Function = @convention(c) (AnyObject, Selector, NSImage?, NSPoint, UInt) -> Void
        unsafeBitCast(method(for: selector), to: Function.self)(self, selector, nil, point, operation.rawValue)
    }

    /// WebKit은 Swift에서 재정의할 수 없는 옛 함수로 끌기를 시작한다.
    private static let interceptsDrags: Bool = {
        let selector = NSSelectorFromString("dragImage:at:offset:event:pasteboard:source:slideBack:")
        guard let original = class_getInstanceMethod(NSView.self, selector) else { return false }
        typealias Function = @convention(c) @MainActor (
            NSView, Selector, NSImage?, NSPoint, NSSize, NSEvent?, NSPasteboard?, AnyObject?, Bool
        ) -> Void
        let callOriginal = unsafeBitCast(method_getImplementation(original), to: Function.self)
        let block: @convention(block) @MainActor (NSView, NSImage?, NSPoint, NSSize, NSEvent?, NSPasteboard?, AnyObject?, Bool) -> Void = {
            view, image, point, offset, event, pasteboard, source, slidesBack in
            if let page = view as? PageView, page.capturesDrag {
                page.capturedDrag = pasteboard
            } else if let page = view as? PageView, page.isPressedByAI {
                // 이미 멈춘 AI의 끌기가 늦게 왔다. 맥에 넘기면 사용자의 마우스에 붙는다.
                page.endDrag(at: .zero, [])
            } else {
                callOriginal(view, selector, image, point, offset, event, pasteboard, source, slidesBack)
            }
        }
        return class_addMethod(PageView.self, selector, imp_implementationWithBlock(block), method_getTypeEncoding(original))
    }()
}

/// 맥이 끌기 도중에 웹뷰에 주는 정보를 대신한다.
@MainActor
private final class DragInfo: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let draggingDestinationWindow: NSWindow?
    let draggingSource: Any?
    var draggingLocation = NSPoint.zero
    let draggingSourceOperationMask: NSDragOperation = .every
    let draggingSequenceNumber = Int.random(in: 1...Int(Int32.max))
    var draggedImageLocation: NSPoint { draggingLocation }
    let draggedImage: NSImage? = nil
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    let springLoadingHighlight = NSSpringLoadingHighlight.none

    init(pasteboard: NSPasteboard, window: NSWindow, source: Any) {
        draggingPasteboard = pasteboard
        draggingDestinationWindow = window
        draggingSource = source
    }

    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
}
