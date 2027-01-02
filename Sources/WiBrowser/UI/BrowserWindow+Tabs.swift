import AppKit

/// 탭을 여닫고, 묶고, 나란히 보고, AI에게 넘긴다. 메뉴와 탭 줄이 부른다.
extension BrowserWindow {
    /// 커서는 새 탭 화면의 검색칸이 가져간다.
    @objc func newTab() { store.open(nil, select: true) }
    @objc func newAITab() { store.open(nil, profile: .ai, select: true) }

    @objc func closeTab() {
        guard let tab = store.selected else { return }
        // 고정한 탭은 실수로 닫지 않게 한다.
        if tab.isPinned, tab.rules.isUsersTab { return notice = Notice("고정한 탭입니다. 닫으려면 탭 줄에서 그 탭을 오른쪽 클릭하세요.") }
        store.close(tab)
    }

    @objc func reopenTab() {
        if store.canReopen { store.reopenClosed() } else { notice = Notice("다시 열 탭이 없습니다.") }
    }

    @objc func findTab() { showsTabFinder = true }
    @objc func nextTab() { step(1) }

    @objc func previousTab() { step(-1) }

    func step(_ offset: Int) {
        let tabs = store.ordered
        guard let index = tabs.firstIndex(where: { $0 === store.selected }) else { return }
        store.select(tabs[(index + offset + tabs.count) % tabs.count])
    }

    @objc func togglePin() {
        guard let tab = store.selected, tab.rules.belongsToUser else { return notice = Notice("내 탭만 고정할 수 있습니다.") }
        store.pin(tab, !tab.isPinned)
        Announcer.say(tab.isPinned ? "탭을 고정했습니다" : "고정을 풀었습니다")
    }

    @objc func groupTab() {
        guard let tab = store.selected, tab.rules.belongsToUser else { return notice = Notice("내 탭만 묶을 수 있습니다.") }
        Task { await newGroup(with: tab) }
    }

    @objc func ungroupTab() {
        guard let tab = store.selected, tab.group != nil else { return notice = Notice("묶음에 든 탭이 아닙니다.") }
        store.move(tab, to: nil)
        Announcer.say("묶음에서 뺐습니다")
    }

    func newGroup(with tab: Tab) async {
        guard let name = await askName("새 탭 묶음의 이름", "") else { return }
        // 묻는 동안 페이지가 탭을 닫았을 수 있다.
        guard store.tabs.contains(where: { $0 === tab }) else { return notice = Notice("그사이 탭이 닫혀 묶지 않았습니다.") }
        store.group(tab, named: name)
    }

    func rename(_ group: TabGroup) async {
        if let name = await askName("탭 묶음의 이름", group.name) { store.rename(group, name) }
    }

    /// `tab`을 옆에 보인다. 내 탭은 왼쪽에, AI의 탭은 오른쪽에 둔다.
    func showBeside(_ tab: Tab) {
        store.split(with: tab, onLeft: tab.owner == nil && store.selected?.owner != nil)
    }

    /// 나눠 보는 다른 쪽을 고른다.
    @objc func switchSide() {
        guard let beside = store.beside else { return notice = Notice("화면을 나눴을 때만 쓸 수 있습니다.") }
        store.select(beside)
        Announcer.say(beside.label)
    }

    /// 옆에 보일 탭을 골라 나누거나, 나눈 것을 끝낸다.
    @objc func toggleSplit() {
        if store.beside != nil {
            store.unsplit()
            return Announcer.say("화면 나누기를 끝냈습니다")
        }
        guard let selected = store.selected else { return }
        if selected.owner != nil {
            showBeside(store.tabs.last { $0.owner == nil } ?? store.open(nil, select: false))
        } else {
            let working = agents.sessions.last { $0.connected && $0.currentTab?.store === store }?.currentTab
            showBeside(working ?? store.tabs.last { $0 !== selected } ?? store.open(nil, select: false))
        }
        store.dismissNotice()
        if let beside = store.beside { Announcer.say("\(beside.label)을(를) 옆에 엽니다") }
    }

    /// 탭을 넘길 수 있는 AI.
    var receivers: [Session] { agents.sessions.filter { $0.connected && $0.admitted == true } }

    func give(_ tab: Tab, to session: Session) async {
        guard agents.canGive(tab), let host = tab.url?.host() else {
            return notice = Notice("이 탭은 AI에게 넘길 수 없습니다. 웹페이지가 열린 내 탭만 넘길 수 있습니다.")
        }
        let isSure = await confirm(
            "이 탭을 \(session.label)에게 넘길까요?",
            "\(host)에 로그인되어 있으면 AI도 그 화면을 읽고 조작할 수 있습니다. 결제나 삭제 같은 위험한 일은 그대로 먼저 묻습니다.\n\nAI는 \(host) 밖으로 나가지 못합니다. 페이지를 다시 열기 때문에 쓰던 글이 사라지거나, 사이트에 따라 로그인이 풀릴 수 있습니다."
                + (tab.isFormResult ? "\n\n지금 화면은 양식을 보낸 결과라, 넘기면 다시 볼 수 없습니다." : ""),
            "넘기기")
        // 묻는 동안 다른 사이트로 옮겨 갔으면 허락한 것과 다르다.
        guard isSure else { return }
        let isElsewhere = tab.store !== agents.store
        guard tab.url?.host() == host, agents.give(tab, to: session) != nil else {
            return notice = Notice("그사이 페이지나 연결이 바뀌어 넘기지 않았습니다.")
        }
        // 이 창은 마지막 탭을 넘기면 닫힌다. 탭이 간 첫 창에서 알린다.
        if isElsewhere { (first ?? self).notice = Notice("넘긴 탭을 AI의 탭이 모인 이 창으로 옮겼습니다.") }
        Announcer.say("\(session.label)에게 넘겼습니다")
    }

    /// 보고 있는 탭이 움직이지 않은 이유와 할 일을 알린다.
    func explainStaying(_ session: Session, _ host: String) {
        guard let tab = store.selected, tab.isGiven, tab.owner === session else { return }
        notice = Notice("\(session.label)에게 넘긴 탭이라 \(host)(으)로 가지 않았습니다. 직접 가려면 주소창의 ‘되찾기’를 누르세요.")
    }

    func takeBack(_ tab: Tab) {
        agents.takeBack(tab)
        Announcer.say("탭을 되찾았습니다")
    }
}
