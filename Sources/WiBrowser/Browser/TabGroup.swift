import Foundation
import Observation

/// 사용자가 이름을 붙여 묶은 탭들. 탭이 모두 빠지면 사라진다.
@MainActor @Observable
final class TabGroup: Identifiable {
    let id: UUID
    var name: String
    var isCollapsed: Bool

    init(name: String) { (id, self.name, isCollapsed) = (UUID(), name, false) }
    init(_ saved: SavedGroup) { (id, name, isCollapsed) = (saved.id, saved.name, saved.isCollapsed) }
    var saved: SavedGroup { SavedGroup(id: id, name: name, isCollapsed: isCollapsed) }
}
