import AppKit

@MainActor
enum MainMenu {
    private struct Item {
        var title: String
        var action: Selector
        var key = ""
        var shift = false
        var option = false
        var target: AnyObject?
    }

    /// 메뉴마다 단축키가 있는 항목.
    static func shortcuts(in menu: NSMenu?) -> [(menu: String, items: [(title: String, keys: String)])] {
        (menu?.items ?? []).compactMap { top in
            let items = (top.submenu?.items ?? []).filter { !$0.keyEquivalent.isEmpty }.map { item in
                let flags = item.keyEquivalentModifierMask, marks: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
                return (item.title, marks.filter { flags.contains($0.0) }.map(\.1).joined() + item.keyEquivalent.uppercased())
            }
            return items.isEmpty ? nil : (top.submenu?.title ?? top.title, items)
        }
    }

    static func make(_ browser: BrowserWindow) -> NSMenu {
        func own(_ title: String, _ action: Selector, _ key: String = "", shift: Bool = false, option: Bool = false) -> Item {
            Item(title: title, action: action, key: key, shift: shift, option: option, target: browser)
        }
        let menu = NSMenu()
        add(menu, "wi browser", [
            own("설정…", #selector(BrowserWindow.openSettings), ","),
            own("AI 앱 연결…", #selector(BrowserWindow.openConnections)),
            own("확장 프로그램…", #selector(BrowserWindow.openExtensions)),
            Item(title: "wi browser 가리기", action: #selector(NSApplication.hide(_:)), key: "h"),
            Item(title: "wi browser 종료", action: #selector(NSApplication.terminate(_:)), key: "q"),
        ])
        add(menu, "파일", [
            own("새 탭", #selector(BrowserWindow.newTab), "t"),
            own("새 AI 프로필 탭", #selector(BrowserWindow.newAITab), "n", shift: true),
            own("닫은 탭 다시 열기", #selector(BrowserWindow.reopenTab), "t", shift: true),
            own("주소 입력", #selector(BrowserWindow.focusAddress), "l"),
            own("탭 닫기", #selector(BrowserWindow.closeTab), "w"),
        ])
        add(menu, "편집", [
            Item(title: "실행 취소", action: Selector(("undo:")), key: "z"),
            Item(title: "다시 실행", action: Selector(("redo:")), key: "z", shift: true),
            Item(title: "잘라내기", action: #selector(NSText.cut(_:)), key: "x"),
            Item(title: "복사", action: #selector(NSText.copy(_:)), key: "c"),
            Item(title: "붙여넣기", action: #selector(NSText.paste(_:)), key: "v"),
            Item(title: "전체 선택", action: #selector(NSText.selectAll(_:)), key: "a"),
            own("페이지에서 찾기", #selector(BrowserWindow.openFind), "f"),
            own("다음 찾기", #selector(BrowserWindow.findNext), "g"),
            own("이전 찾기", #selector(BrowserWindow.findPrevious), "g", shift: true),
            own("고른 글 번역", #selector(BrowserWindow.translateSelection), "e", shift: true),
        ])
        add(menu, "보기", [
            own("뒤로", #selector(BrowserWindow.back), "["),
            own("앞으로", #selector(BrowserWindow.forward), "]"),
            own("새로고침", #selector(BrowserWindow.reload), "r"),
            own("확대", #selector(BrowserWindow.zoomIn), "="),
            own("축소", #selector(BrowserWindow.zoomOut), "-"),
            own("기본 크기", #selector(BrowserWindow.zoomReset), "0"),
            own("탭 줄 보이기/숨기기", #selector(BrowserWindow.toggleTabBar), "s", shift: true),
            own("화면 나누기/끝내기", #selector(BrowserWindow.toggleSplit), "\\"),
            own("나눈 화면의 다른 쪽으로", #selector(BrowserWindow.switchSide), "\\", shift: true),
            own("본문 크게 보기", #selector(BrowserWindow.toggleReader), "b", shift: true),
            own("본문 소리로 읽기/멈추기", #selector(BrowserWindow.readAloud), "r", shift: true),
            own("읽기 끝내기", #selector(BrowserWindow.stopReading)),
            own("실시간 자막", #selector(BrowserWindow.toggleCaptions), "k", shift: true),
            own("영상 작은 창", #selector(BrowserWindow.toggleFloatingVideo), "i", shift: true),
            own("화면 설명", #selector(BrowserWindow.describeScreen), "d", shift: true),
            own("구글 번역", #selector(BrowserWindow.toggleTranslator), "l", shift: true),
            own("AI 활동", #selector(BrowserWindow.toggleActivity), "a", shift: true),
            own("AI 작업 기록…", #selector(BrowserWindow.openActivityHistory)),
            own("AI 모두 멈춤", #selector(BrowserWindow.pauseAll), "."),
        ])
        add(menu, "방문 기록", [
            own("방문 기록 보기", #selector(BrowserWindow.openHistory), "y"),
        ])
        add(menu, "북마크", [
            own("북마크 패널", #selector(BrowserWindow.toggleBookmarks), "b", option: true),
            own("북마크 넣기/빼기", #selector(BrowserWindow.toggleBookmark), "d"),
        ])
        add(menu, "윈도우", [
            Item(title: "최소화", action: #selector(NSWindow.performMiniaturize(_:)), key: "m"),
            own("열린 탭 찾기…", #selector(BrowserWindow.findTab), "f", shift: true),
            own("탭 고정/풀기", #selector(BrowserWindow.togglePin), "p", shift: true),
            own("새 묶음에 넣기…", #selector(BrowserWindow.groupTab)),
            own("묶음에서 빼기", #selector(BrowserWindow.ungroupTab)),
            own("다음 탭", #selector(BrowserWindow.nextTab), "]", shift: true),
            own("이전 탭", #selector(BrowserWindow.previousTab), "[", shift: true),
        ])
        return menu
    }

    /// 창을 바꾸면 메뉴가 그 창에 쓰인다.
    static func retarget(_ menu: NSMenu?, to browser: BrowserWindow) {
        for item in (menu?.items ?? []).flatMap({ $0.submenu?.items ?? [] }) where item.target is BrowserWindow { item.target = browser }
    }

    private static func add(_ main: NSMenu, _ title: String, _ items: [Item]) {
        let menu = NSMenu(title: title)
        for item in items {
            let entry = menu.addItem(withTitle: item.title, action: item.action, keyEquivalent: item.key)
            entry.target = item.target
            entry.keyEquivalentModifierMask = [.command]
            if item.shift { entry.keyEquivalentModifierMask.insert(.shift) }
            if item.option { entry.keyEquivalentModifierMask.insert(.option) }
        }
        main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
    }
}
