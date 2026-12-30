import Foundation

/// 닫은 탭과 있던 자리. 다시 열 수 있게 메모리에만 두고, 앱을 끄면 잊는다.
struct ClosedTabs {
    struct Item {
        let tab: SavedTab
        /// 묶음의 마지막 탭이었으면 묶음도 되살린다.
        let group: SavedGroup?
        let index: Int
    }
    private var items: [Item] = []
    var isEmpty: Bool { items.isEmpty }

    mutating func add(_ item: Item) {
        items.append(item)
        if items.count > 25 { items.removeFirst() }
    }
    mutating func takeLast() -> Item? { items.popLast() }
    mutating func forget(_ url: URL) { items.removeAll { $0.tab.url?.recordable == url } }
    mutating func removeAll() { items.removeAll() }
}
