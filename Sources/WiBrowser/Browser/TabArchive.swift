import Foundation
import WiProtocol

struct SavedTab: Codable {
    var title: String
    var url: URL?
    var profile: Profile
    var state: Data?
}

struct SavedTabs: Codable {
    var tabs: [SavedTab]
    var selected: Int
}
