import AppKit
import Observation
import WebKit

@MainActor @Observable
final class DownloadItem: Identifiable {
    enum State: Equatable { case running, done, failed(String) }
    let name: String
    let file: URL
    var progress = 0.0
    var state = State.running
    @ObservationIgnored var watcher: NSKeyValueObservation?

    init(name: String, file: URL) {
        self.name = name
        self.file = file
    }
}

/// 사용자의 탭에서 시작한 다운로드만 받는다. AI 탭의 다운로드는 `TabStore`가 막는다.
@MainActor @Observable
final class Downloads: NSObject {
    private(set) var items: [DownloadItem] = []
    @ObservationIgnored private var active: [ObjectIdentifier: DownloadItem] = [:]
    private let folder: URL

    init(folder: String) { self.folder = URL(filePath: folder, directoryHint: .isDirectory) }

    func start(_ download: WKDownload) { download.delegate = self }
    func clearFinished() { items.removeAll { $0.state != .running } }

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
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = Self.destination(for: suggestedFilename, in: folder)
        let item = DownloadItem(name: file.lastPathComponent, file: file)
        item.watcher = download.progress.observe(\.fractionCompleted) { [weak item] progress, _ in
            let value = progress.fractionCompleted
            Task { @MainActor [weak item] in item?.progress = value }
        }
        items.insert(item, at: 0)
        active[ObjectIdentifier(download)] = item
        return file
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let item = active.removeValue(forKey: ObjectIdentifier(download)) else { return }
        // 실행 파일을 열 때 macOS가 검사하도록 인터넷에서 받은 파일이라고 표시한다.
        var file = item.file
        var values = URLResourceValues()
        values.quarantineProperties = [
            kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload, kLSQuarantineAgentNameKey as String: "wi-browser",
        ]
        try? file.setResourceValues(values)
        item.progress = 1
        item.state = .done
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        active.removeValue(forKey: ObjectIdentifier(download))?.state = .failed(error.localizedDescription)
    }
}
