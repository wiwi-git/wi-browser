import WebKit
import WiProtocol

/// 쿠키와 로그인 상태를 담는 저장소. 둘은 서로 섞이지 않는다.
enum Profile: String, Codable {
    case personal, ai

    static let userAgentName = "Version/26.0 Safari/605.1.15"

    @MainActor
    func dataStore(_ paths: AppPaths) -> WKWebsiteDataStore {
        // 테스트는 메모리에만 두거나, 재실행을 시험할 때만 따로 정한 저장소를 쓴다.
        if paths.isTest { return paths.testStore.map { WKWebsiteDataStore(forIdentifier: $0) } ?? .nonPersistent() }
        let id = switch self {
        case .personal: "6E0B5B0C-4C1D-4E0E-9B7C-0A1B2C3D4E5F"
        case .ai: "B2D7C4E1-93A6-4F58-8E21-7C5D90AB3F64"
        }
        return WKWebsiteDataStore(forIdentifier: UUID(uuidString: id)!)
    }

    /// 확장이 저장하는 설정도 프로필마다 나눈다.
    @MainActor
    func extensionStorage(_ paths: AppPaths) -> WKWebExtensionController.Configuration {
        if paths.isTest { return self == .personal ? paths.testStore.map { .init(identifier: $0) } ?? .nonPersistent() : .nonPersistent() }
        let id = switch self {
        case .personal: "0D4B5C52-7A0E-4A39-9C5B-5E1F3C7A9B10"
        case .ai: "8F1E2D3C-4B5A-4968-8776-A5B4C3D2E1F0"
        }
        return .init(identifier: UUID(uuidString: id)!)
    }

    @MainActor
    func configuration(_ paths: AppPaths) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore(paths)
        configuration.applicationNameForUserAgent = Self.userAgentName
        configuration.preferences.isElementFullscreenEnabled = true
        // AI의 탭이 화면에 창을 띄우지 않게 개인 탭에서만 켠다.
        configuration.preferences.allowFloatingVideo(self == .personal)
        if self == .ai { configuration.preferences.inactiveSchedulingPolicy = .none }
        return configuration
    }
}
