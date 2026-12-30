import AppKit
import Observation
import WebKit

@MainActor @Observable
final class DownloadItem: Identifiable {
    enum State: Equatable { case running, done, failed(String) }
    let name: String
    let file: URL
    /// 사람과 AI에게 보일 경로. URL의 경로는 한글을 "ㅅㅜ"처럼 풀어 놓는다.
    var path: String { file.deletingLastPathComponent().path + "/" + name }
    var progress = 0.0
    var state = State.running
    @ObservationIgnored var watcher: NSKeyValueObservation?

    init(name: String, file: URL) {
        self.name = name.precomposedStringWithCanonicalMapping
        self.file = file
    }
}

/// 허용된 다운로드를 받는다. AI 탭의 다운로드는 `TabStore`가 먼저 사용자에게 묻는다.
@MainActor @Observable
final class Downloads: NSObject {
    private(set) var items: [DownloadItem] = []
    @ObservationIgnored private var active: [ObjectIdentifier: DownloadItem] = [:]
    @ObservationIgnored private var waiting: [ObjectIdentifier: (DownloadItem) -> Void] = [:]
    /// 사용자가 거절해 스스로 그만둔 다운로드. 실패로 알리지 않는다.
    @ObservationIgnored private var refused: Set<ObjectIdentifier> = []
    /// 이름을 안 뒤에 허락을 받아야 하는 다운로드.
    @ObservationIgnored private var asking: [ObjectIdentifier: (String) async -> Bool] = [:]
    private let standard: URL
    private let chosen: () -> String?
    /// 고른 폴더가 없어졌거나 뽑은 디스크에 있으면 "다운로드" 폴더에 받는다.
    var folder: URL {
        if let chosen = chosen(), FileManager.default.isWritableFile(atPath: chosen) { return URL(filePath: chosen, directoryHint: .isDirectory) }
        return standard
    }

    init(folder: String, chosen: @escaping () -> String? = { nil }) {
        standard = URL(filePath: folder, directoryHint: .isDirectory)
        self.chosen = chosen
    }

    /// 저장할 파일이 정해지거나 그 전에 실패하면 `onItem`을 한 번 부른다.
    /// `ask`를 주면 저장하기 전에 파일 이름으로 묻고, 거절하면 아무것도 남기지 않는다.
    func start(_ download: WKDownload, asking ask: ((String) async -> Bool)? = nil, onItem: @escaping (DownloadItem) -> Void) {
        asking[ObjectIdentifier(download)] = ask
        waiting[ObjectIdentifier(download)] = onItem
        download.delegate = self
    }
    func clearFinished() { items.removeAll { $0.state != .running } }

    /// 파일 URL을 거치면 한글 이름이 풀려 저장되고, Windows로 보내면 "ㅅㅜㅈㅓㅇ"처럼 보인다. 합친 이름으로 다시 적는다.
    /// FileManager도 이름을 풀어 쓰므로 `rename`에 글자를 그대로 준다.
    private static func composeName(of item: DownloadItem) {
        let old = item.file.path, new = item.path
        guard !old.utf8.elementsEqual(new.utf8) else { return }
        // APFS는 두 이름을 같은 파일로 본다. 다르게 보는 디스크에서 다른 파일이 있으면 덮어쓰지 않는다.
        var from = stat(), to = stat()
        guard lstat(old, &from) == 0, lstat(new, &to) != 0 || from.st_ino == to.st_ino && from.st_dev == to.st_dev else { return }
        rename(old, new)
    }

    /// 서버가 준 이름에서 경로를 떼고, 있는 파일을 덮어쓰지 않는 이름을 고른다.
    static func destination(for suggested: String, in folder: URL) -> URL {
        var name = suggested.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        while name.hasPrefix(".") { name.removeFirst() }
        if name.isEmpty { name = "download" }
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var url = folder.appending(path: name)
        var count = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appending(path: "\(base) \(count)" + (ext.isEmpty ? "" : ".\(ext)"))
            count += 1
        }
        return url
    }
}

extension Downloads: WKDownloadDelegate {
    func download(
        _ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String
    ) async -> URL? {
        if let ask = asking.removeValue(forKey: ObjectIdentifier(download)), await !ask(suggestedFilename) {
            waiting[ObjectIdentifier(download)] = nil
            refused.insert(ObjectIdentifier(download))
            return nil
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = Self.destination(for: suggestedFilename, in: folder)
        let item = DownloadItem(name: file.lastPathComponent, file: file)
        item.watcher = download.progress.observe(\.fractionCompleted) { [weak item] progress, _ in
            let value = progress.fractionCompleted
            Task { @MainActor [weak item] in item?.progress = value }
        }
        items.insert(item, at: 0)
        active[ObjectIdentifier(download)] = item
        waiting.removeValue(forKey: ObjectIdentifier(download))?(item)
        return file
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let item = active.removeValue(forKey: ObjectIdentifier(download)) else { return }
        // 실행 파일을 열 때 macOS가 검사하도록 인터넷에서 받은 파일이라고 표시한다.
        var file = item.file
        var values = URLResourceValues()
        values.quarantineProperties = [
            kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload, kLSQuarantineAgentNameKey as String: "wi browser",
        ]
        try? file.setResourceValues(values)
        Self.composeName(of: item)
        item.progress = 1
        item.state = .done
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        asking[ObjectIdentifier(download)] = nil
        if refused.remove(ObjectIdentifier(download)) != nil { return }
        // 저장할 곳을 정하기 전에 실패하면 항목이 없으므로 만들어서 알린다.
        let item = active.removeValue(forKey: ObjectIdentifier(download)) ?? {
            let name = download.originalRequest?.url?.lastPathComponent ?? "다운로드"
            let item = DownloadItem(name: name, file: folder.appending(path: name))
            items.insert(item, at: 0)
            return item
        }()
        item.state = .failed(error.localizedDescription)
        waiting.removeValue(forKey: ObjectIdentifier(download))?(item)
    }
}
