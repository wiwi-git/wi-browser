import Foundation

/// 끝난 도구 호출 하나. 입력한 글과 주소의 쿼리는 담지 않는다.
struct ActivityRecord: Codable, Equatable, Sendable {
    let time: Date
    let ai: String
    /// 연결을 구분하는 값. 이름의 번호는 앱을 켤 때마다 1부터 다시 시작한다.
    let session: String
    let tool: String
    let detail: String
    /// 오류 코드. 성공했으면 nil.
    let error: String?
    let host: String

    /// 띄어 쓴 낱말이 모두 들어 있으면 맞는 기록이다.
    func matches(_ query: String) -> Bool {
        let text = [ai, tool, detail, host, error ?? ""].joined(separator: "\n")
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { text.localizedCaseInsensitiveContains($0) }
    }
}

/// AI의 작업 기록을 하루에 한 파일씩 보관한다. 파일은 전용 큐에서만 다뤄 화면을 멈추지 않는다.
final class ActivityLog: Sendable {
    static let daysKept = 30
    private let folder: URL
    private let queue = DispatchQueue(label: "activity-log", qos: .utility)

    init(folder: String) {
        self.folder = URL(filePath: folder, directoryHint: .isDirectory)
        prune(now: .now)
    }

    func add(_ record: ActivityRecord) {
        queue.async { self.write(record) }
    }

    /// 앞서 맡긴 쓰기가 모두 끝날 때까지 기다린다. 앱을 끌 때 부른다.
    func flush() { queue.sync {} }

    /// 최근 것부터 돌려준다.
    func records() async -> [ActivityRecord] {
        await withCheckedContinuation { done in
            queue.async { done.resume(returning: self.files().flatMap(self.read).sorted { $0.time > $1.time }) }
        }
    }

    func clear() async {
        await withCheckedContinuation { done in
            queue.async {
                self.files().forEach { try? FileManager.default.removeItem(at: $0) }
                done.resume()
            }
        }
    }

    /// 보관 기간이 지난 파일을 지운다.
    func prune(now: Date) {
        queue.async {
            guard let oldest = Calendar.current.date(byAdding: .day, value: -Self.daysKept, to: now) else { return }
            let limit = Self.name(for: oldest)
            for file in self.files() where file.lastPathComponent < limit { try? FileManager.default.removeItem(at: file) }
        }
    }

    // MARK: 파일. 큐 안에서만 부른다.

    private static func name(for date: Date) -> String {
        let day = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d.jsonl", day.year!, day.month!, day.day!)
    }

    /// 우리가 만든 이름의 파일만 고른다. 다른 파일은 읽거나 지우지 않는다.
    private func files() -> [URL] {
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return all.filter { $0.lastPathComponent.wholeMatch(of: /\d{4}-\d{2}-\d{2}\.jsonl/) != nil }
    }

    private func write(_ record: ActivityRecord) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        guard let line = try? encoder.encode(record) else { return }
        try? FileManager.default.createDirectory(
            at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = folder.appending(path: Self.name(for: record.time)).path
        // 날이 바뀌어 새 파일을 만들 때도 오래된 파일을 지운다. 앱을 며칠씩 켜 둘 수 있다.
        if !FileManager.default.fileExists(atPath: path) { prune(now: record.time) }
        let descriptor = open(path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try? file.write(contentsOf: line + Data("\n".utf8))
    }

    /// 쓰다가 끊긴 줄은 건너뛴다.
    private func read(_ file: URL) -> [ActivityRecord] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let lines = (try? Data(contentsOf: file))?.split(separator: UInt8(ascii: "\n")) ?? []
        return lines.compactMap { try? decoder.decode(ActivityRecord.self, from: Data($0)) }
    }
}
