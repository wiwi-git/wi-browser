import Foundation

/// 탭을 정리하고 찾기.
extension TabStore {
    var pinned: [Tab] { tabs.filter { $0.isPinned && $0.rules.belongsToUser } }
    /// 고정하지도 묶지도 않은 내 탭.
    var loose: [Tab] { tabs.filter { !$0.isPinned && $0.group == nil && $0.rules.belongsToUser } }
    func tabs(in group: TabGroup) -> [Tab] { tabs.filter { $0.group === group && $0.rules.belongsToUser } }

    /// 사이드바에 보이는 차례. 접은 묶음의 탭은 지금 보는 것만 남긴다.
    var ordered: [Tab] {
        pinned + groups.flatMap { group in tabs(in: group).filter { !group.isCollapsed || $0 === selected } } + loose
            + tabs.filter { !$0.rules.belongsToUser }.sorted { $0.sidebarOrder < $1.sidebarOrder }
    }

    /// 띄어 쓴 낱말이 제목이나 주소에 모두 든 탭.
    func find(_ query: String) -> [Tab] {
        let words = query.split(separator: " ")
        return tabs.filter { tab in
            let text = tab.label + " " + (tab.shownURL?.absoluteString.removingPercentEncoding ?? tab.shownURL?.absoluteString ?? "")
            return words.allSatisfy { text.localizedStandardContains($0) }
        }
    }
}
