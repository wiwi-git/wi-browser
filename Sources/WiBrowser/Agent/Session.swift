import AppKit
import Observation

/// MCP 연결 하나.
@MainActor @Observable
final class Session: Identifiable {
    @Observable
    final class Entry: Identifiable {
        enum State: Equatable { case running, done, failed(String) }
        let title: String
        let start = Date.now
        fileprivate(set) var detail = ""
        fileprivate(set) var state = State.running
        init(_ title: String) { self.title = title }
        func finish(_ state: State) { self.state = state }
    }
    /// AI가 사용자에게 넘긴 일. 답할 때까지 그 AI의 다른 도구는 멈춘다.
    struct Handover { let reason: String; var done: Bool? }

    let id: Int
    /// 앱을 다시 켜도 겹치지 않는 구분값. 보관하는 기록에 쓴다.
    let key = String(UUID().uuidString.prefix(8))
    weak var currentTab: Tab?
    /// 클라이언트가 스스로 밝힌 이름이라 믿지 않는다. 화면에 구분용으로만 쓴다.
    private(set) var client = "알 수 없는 AI"
    @ObservationIgnored var program = ""
    private(set) var entries: [Entry] = []
    private(set) var pauseReason: String?
    var handover: Handover?
    /// 이 AI가 받은 파일.
    @ObservationIgnored private(set) var downloads: [DownloadItem] = []
    /// 승인받지 못해 받지 않은 파일과 이유.
    @ObservationIgnored private(set) var missedDownloads: [String] = []
    /// 도구를 부르지 않는 동안 사용자가 한 일. 다음 도구 결과에 싣는다.
    @ObservationIgnored private var news: [String] = []
    var connected = true

    // 권한. PolicyGate만 바꾼다.
    @ObservationIgnored var admitted: Bool?
    @ObservationIgnored var grantedSites: Set<String> = []
    @ObservationIgnored var refusedSites: Set<String> = []
    /// 도구 호출 하나에서 사용자를 기다릴 수 있는 마지막 시각.
    @ObservationIgnored var askUntil = ContinuousClock.now
    @ObservationIgnored var cancelRunning: (() -> Void)?

    init(id: Int) { self.id = id }

    func introduce(_ name: String?) {
        guard let name, admitted == nil else { return }
        let clean = name.filter { $0.isLetter || $0.isNumber || " -_.".contains($0) }.prefix(40)
        if !clean.isEmpty { client = String(clean) }
    }

    var label: String {
        let low = client.lowercased()
        return (low.contains("claude") ? "Claude" : low.contains("codex") ? "Codex" : client) + " \(id)"
    }

    var nsColor: NSColor { [.systemPurple, .systemOrange, .systemTeal, .systemPink, .systemGreen, .systemIndigo][id % 6] }

    var isPaused: Bool { pauseReason != nil }

    /// 진행 중인 동작까지 취소한다. 다시 시작은 사용자만 할 수 있다.
    func pause(_ reason: String) {
        guard !isPaused else { return }
        pauseReason = reason
        cancelRunning?()
    }
    func resume() {
        pauseReason = nil
        refusedSites.removeAll()
    }

    func received(_ item: DownloadItem) { downloads.append(item) }
    func missed(download reason: String) { missedDownloads.append(reason) }

    func tell(_ text: String) { news.append(text) }
    func takeNews() -> String {
        defer { news.removeAll() }
        return news.map { "! " + $0 + "\n" }.joined()
    }

    func begin(_ title: String) -> Entry {
        let entry = Entry(title)
        entries.append(entry)
        if entries.count > 200 { entries.removeFirst() }
        return entry
    }
    /// 지금 하는 일을 덧붙인다. 입력한 글 자체는 남기지 않는다.
    func note(_ detail: String) { entries.last?.detail = String(detail.prefix(120)) }
}
