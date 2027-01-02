import AppKit

/// 창이 여럿일 때. AI의 탭은 늘 첫 창에 있고, 첫 창을 닫으면 남은 창 하나가 그 자리를 이어받는다.
extension BrowserWindow {
    /// 첫 창부터 모두.
    var all: [BrowserWindow] { [first ?? self] + (first ?? self).others }
    /// 사용자가 마지막으로 쓴 창.
    var front: BrowserWindow { all.first { $0.store === store.front } ?? self }

    /// 탭 줄에서 끌던 탭을 놓았다. 이 창 안이면 false를 준다.
    func drop(_ tab: Tab, at place: NSPoint) -> Bool {
        guard !window.frame.contains(place) else { return false }
        if let other = receiver(at: place) { bring(tab, to: other) } else { openInNewWindow(tab, at: place) }
        return true
    }

    /// 창 밖의 이 자리에 놓으면 일어날 일.
    func dropInfo(at place: NSPoint) -> String? {
        if window.frame.contains(place) { return nil }
        return receiver(at: place) != nil ? "이 창으로 옮기기" : store.tabs.count == 1 ? "창 옮기기" : "새 창으로 열기"
    }

    /// 도구 막대와 탭 줄이 이 자리에 보이는 다른 창.
    private func receiver(at place: NSPoint) -> BrowserWindow? {
        all.first {
            let window = $0.window, top = Toolbar.height + TabBar.height
            return $0 !== self && window.isVisible && window.isOnActiveSpace && window.attachedSheet == nil
                && NSRect(x: window.frame.minX, y: window.frame.maxY - top, width: window.frame.width, height: top).contains(place)
                && $0.isUncovered(place)
        }
    }

    private func bring(_ tab: Tab, to other: BrowserWindow) {
        guard store.move([tab], to: other.store) else { return refuseMoving() }
        other.store.select(tab)
        other.window.makeKeyAndOrderFront(nil)
        Announcer.say("탭을 다른 창으로 옮겼습니다")
    }

    /// 탭을 새 창으로 떼어 낸다. 페이지는 다시 열지 않는다. `place`는 마우스를 놓은 화면의 자리다.
    @discardableResult
    func openInNewWindow(_ tab: Tab, at place: NSPoint? = nil) -> BrowserWindow? {
        let isFullScreen = window.styleMask.contains(.fullScreen)
        let size = isFullScreen ? NSSize(width: 1100, height: 760) : window.frame.size
        let corner = place.map { NSPoint(x: $0.x - 160, y: $0.y + Toolbar.height + TabBar.height / 2) } ?? NSPoint(x: window.frame.minX + 30, y: window.frame.maxY - 30)
        let screen = NSScreen.screens.first { screen in place.map(screen.frame.contains) ?? false } ?? window.screen ?? NSScreen.main
        let frame = Self.frame(size: size, corner: corner, in: screen?.visibleFrame)
        // 하나뿐인 탭을 떼어 내면 빈 창만 남는다. 창을 옮긴다.
        if store.tabs.count == 1, store.tabs[0] === tab {
            if place != nil, !isFullScreen { window.setFrame(frame, display: true) }
            return nil
        }
        guard store.canMove(tab) else {
            refuseMoving()
            return nil
        }
        let other = BrowserWindow(agents: agents, beside: first ?? self)
        // 웹뷰가 잠시라도 창 없이 있지 않게 새 창을 먼저 짠다.
        other.window.setFrame(frame, display: false)
        other.window.contentView?.layoutSubtreeIfNeeded()
        store.move([tab], to: other.store)
        other.store.select(tab)
        other.window.makeKeyAndOrderFront(nil)
        Announcer.say("새 창으로 옮겼습니다")
        return other
    }

    /// 왼쪽 위가 `corner`인 창. 화면 밖으로 나가지 않게 한다.
    static func frame(size: NSSize, corner: NSPoint, in area: NSRect?) -> NSRect {
        guard let area else { return NSRect(x: corner.x, y: corner.y - size.height, width: size.width, height: size.height) }
        let width = min(size.width, area.width), height = min(size.height, area.height)
        return NSRect(
            x: min(max(corner.x, area.minX), area.maxX - width), y: min(max(corner.y - height, area.minY), area.maxY - height), width: width, height: height)
    }

    private func refuseMoving() { notice = Notice("이 탭은 지금 옮길 수 없습니다. 전체 화면 영상을 끝낸 뒤 다시 해 주세요.") }

    /// 메뉴와 확장, 다른 앱의 링크가 이 창에 쓰인다.
    func becomeFront() {
        store.data.becomeFront(store)
        MainMenu.retarget(NSApp.mainMenu, to: self)
    }

    /// 첫 창을 닫으면 그 창의 탭만 닫고, 남은 창의 탭을 이어받아 그 자리에 선다. AI의 탭과 고정한 탭은 남는다.
    func succeed(_ heir: BrowserWindow) {
        let closing = store.tabs.filter { $0.rules.belongsToUser && !$0.isPinned }, old = heir.window.frame
        let selected = heir.store.selected, beside = heir.store.beside, isLeft = heir.store.panes.first === beside, ratio = heir.store.splitRatio
        // 옮기고 나면 비어서 스스로 닫힌다.
        guard heir.store.move(heir.store.tabs, to: store) else { return heir.refuseMoving() }
        store.unsplit()
        if let selected { store.select(selected) }
        store.close(closing)
        if let beside {
            store.split(with: beside, onLeft: isLeft)
            store.resizeSplit(ratio)
        }
        if !window.styleMask.contains(.fullScreen) { window.setFrame(old, display: true) }
        window.makeKeyAndOrderFront(nil)
    }
}
