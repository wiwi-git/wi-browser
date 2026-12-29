import Foundation
import Observation
import WiProtocol

/// 광고 목록을 받아 광고 차단 확장의 파일을 만든다. 만든 것을 다시 켜는 일은 `Extensions`가 한다.
@MainActor @Observable
final class AdBlockUpdater {
    let lists: [FilterList]
    private(set) var isUpdating = false
    private(set) var problem: String?
    @ObservationIgnored private let folder: URL
    /// 사용자가 끈 목록.
    @ObservationIgnored private let disabled: PrivateFile<[String]>

    init(paths: AppPaths, folder: URL) {
        lists = FilterSource.all.map { FilterList($0, paths: paths) }
        self.folder = folder
        disabled = PrivateFile(path: paths.extensions + "-lists-off.json", paths: paths)
        let off = disabled.read() ?? []
        for list in lists { list.isEnabled = !off.contains(list.source.id) }
    }

    /// 앱이나 목록이 바뀌었으면 만들 파일들. 만드는 데 시간이 걸리므로 그대로면 nil이다.
    func newFiles() async -> [String: Data]? {
        let stamp = stamp
        guard (try? String(contentsOf: folder.appending(path: "stamp"), encoding: .utf8)) != stamp else { return nil }
        do {
            var files = try await AdBlock.files(lists.filter(\.isEnabled).compactMap(\.text))
            files["stamp"] = Data(stamp.utf8)
            return files
        } catch {
            problem = "광고 차단 규칙을 만들지 못했습니다. \(error.localizedDescription)"
            return nil
        }
    }

    /// 다 쓴 뒤에 바꿔치기해, 도중에 실패해도 쓰던 것이 남는다.
    func replace(with files: [String: Data]) {
        let new = folder.deletingLastPathComponent().appending(path: "new-" + folder.lastPathComponent)
        do {
            try? FileManager.default.removeItem(at: new)
            try AdBlock.write(files, to: new)
            if FileManager.default.fileExists(atPath: folder.path) {
                _ = try FileManager.default.replaceItemAt(folder, withItemAt: new)
            } else {
                try FileManager.default.moveItem(at: new, to: folder)
            }
            problem = nil
        } catch {
            problem = "광고 차단 규칙을 저장하지 못했습니다. \(error.localizedDescription)"
        }
    }

    func setEnabled(_ list: FilterList, _ isEnabled: Bool) {
        list.isEnabled = isEnabled
        disabled.write(lists.filter { !$0.isEnabled }.map(\.source.id))
    }

    /// 켜 둔 목록 중 낡은 것을 새로 받고, 바뀌었으면 새 파일들을 넘긴다. `force`면 모두 받는다. 하나를 받지 못해도 나머지는 받는다.
    /// 겹쳐 돌면 옛 규칙이 새 규칙을 덮을 수 있어 한 번에 하나만 한다.
    func update(force: Bool, _ apply: ([String: Data]) async -> Void) async {
        guard !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false }
        var tried: Set<String> = []
        // 받고 만드는 동안 켜고 끈 목록이 있으면 다시 한다.
        repeat {
            let due = lists.filter { $0.isEnabled && (force || $0.isStale) && !tried.contains($0.source.id) }
            tried.formUnion(due.map(\.source.id))
            await withTaskGroup { group in
                for list in due { group.addTask { await list.update() } }
            }
            guard let files = await newFiles() else { return }
            await apply(files)
        } while problem == nil
    }

    private var stamp: String {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "", made = Bundle.main.executableURL.flatMap {
            try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970
        }
        return "\(build) \(made ?? 0) \(lists.map { $0.isEnabled ? $0.date?.timeIntervalSince1970 ?? 0 : -1 })"
    }
}
