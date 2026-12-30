import Foundation
import WiProtocol

struct SavedTab: Codable {
    var title: String
    var url: URL?
    var profile: Profile
    var state: Data?
    // 옛 파일에는 없다.
    var isPinned: Bool?
    var group: UUID?
}

struct SavedGroup: Codable {
    var id: UUID
    var name: String
    var isCollapsed: Bool
}

struct SavedTabs: Codable {
    var tabs: [SavedTab]
    var selected: Int
    var groups: [SavedGroup]?
}
