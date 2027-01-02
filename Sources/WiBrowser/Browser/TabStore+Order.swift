import Foundation

/// 탭을 정리하고 찾기.
extension TabStore {
    var pinned: [Tab] { tabs.filter { $0.isPinned && $0.rules.belongsToUser } }
    /// 고정하지도 묶지도 않은 내 탭.
    var loose: [Tab] { tabs.filter { !$0.isPinned && !isGrouped($0) && $0.rules.belongsToUser } }
    private func isGrouped(_ tab: Tab) -> Bool { groups.contains { $0 === tab.group } }
    func tabs(in group: TabGroup) -> [Tab] { tabs.filter { $0.group === group && $0.rules.belongsToUser } }

    /// 탭 줄에 보일 묶음의 탭. 접었으면 지금 보는 것만 남긴다.
    func shownTabs(in group: TabGroup) -> [Tab] {
        tabs(in: group).filter { tab in !group.isCollapsed || panes.contains { $0 === tab } }
    }

    /// 탭 줄에서 `tab`과 차례를 바꿀 수 있는 탭들. AI의 탭은 옮기지 않는다.
    func row(of tab: Tab) -> [Tab] {
        guard tab.rules.belongsToUser else { return [] }
        return tab.isPinned ? pinned : tab.group.map(shownTabs) ?? loose
    }

    /// 탭 줄에 보이는 차례.
    var ordered: [Tab] {
        pinned + groups.flatMap(shownTabs) + loose
            + tabs.filter { !$0.rules.belongsToUser }.sorted { $0.rules.order < $1.rules.order }
    }

    /// 모든 창에서, 띄어 쓴 낱말이 제목이나 주소에 모두 든 탭.
    func find(_ query: String) -> [Tab] {
        let words = query.split(separator: " ")
        return data.allTabs.filter { tab in
            let text = tab.label + " " + (tab.shownURL?.absoluteString.removingPercentEncoding ?? tab.shownURL?.absoluteString ?? "")
            return words.allSatisfy { text.localizedStandardContains($0) }
        }
    }
}
