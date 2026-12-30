import Foundation

/// 앱이 파일을 두는 곳. `WI_BROWSER_TEST_DIR`을 주면 모든 것을 그 폴더에 두고,
/// 쿠키도 디스크에 남기지 않아 사용자의 프로필과 섞이지 않는다.
public struct AppPaths: Sendable {
    public let support: String
    public let downloads: String
    public let isTest: Bool

    public init(testDirectory: String? = ProcessInfo.processInfo.environment["WI_BROWSER_TEST_DIR"]) {
        isTest = testDirectory != nil
        testStore = isTest ? ProcessInfo.processInfo.environment["WI_BROWSER_TEST_STORE"].flatMap(UUID.init) : nil
        support = testDirectory ?? NSHomeDirectory() + "/Library/Application Support/WiBrowser"
        downloads = testDirectory.map { $0 + "/downloads" } ?? NSHomeDirectory() + "/Downloads"
    }

    /// AI 앱의 설정을 찾는 홈 폴더. 테스트에서는 사용자의 설정을 건드리지 않는다.
    public var home: String { isTest ? support + "/home" : NSHomeDirectory() }
    public var socket: String { support + "/control.sock" }
    /// 재실행을 시험할 때만 쓰는 저장소.
    public var testStore: UUID?
    public var permissions: String { support + "/permissions.json" }
    public var activity: String { support + "/activity" }
    public var tabs: String { support + "/tabs.json" }
    /// 확장마다 폴더 하나.
    public var extensions: String { support + "/extensions" }
    public var extensionList: String { support + "/extensions.json" }
    public var disabledFilterLists: String { support + "/extensions-lists-off.json" }
    public func filterList(_ id: String) -> String { support + "/extensions-\(id).txt" }
    public var securityUpdates: String { support + "/security-updates.json" }
    public var readAloud: String { support + "/read-aloud.json" }
    public var screenDescriber: String { support + "/screen-describer.json" }
    public var captions: String { support + "/captions.json" }
    public var reader: String { support + "/reader.json" }
    public var siteZoom: String { support + "/site-zoom.json" }
    public var preferences: String { support + "/preferences.json" }
    public var history: String { support + "/history.json" }
    public var bookmarks: String { support + "/bookmarks.json" }

    /// 본인만 볼 수 있는 폴더로 만든다.
    public func prepare() throws {
        try FileManager.default.createDirectory(
            atPath: support, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
}
