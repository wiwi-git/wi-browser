import CryptoKit
import Foundation
import Observation
import WiProtocol

/// 광고 목록을 받아 광고 차단 확장의 파일을 만들고, 바뀌면 갈아 끼운다.
@MainActor @Observable
final class AdBlockUpdater {
    let lists: [FilterList]
    private(set) var isUpdating = false
    private(set) var problem: String?
    /// 광고 차단이 켜져 있는지. 꺼져 있으면 스스로 받지 않는다.
    @ObservationIgnored var isNeeded: @MainActor () -> Bool = { true }
    /// 확장을 내리고, 받은 일(파일 바꾸기)을 한 뒤, 다시 켠다.
    @ObservationIgnored var swap: @MainActor (@MainActor () -> Void) async -> Void = { $0() }
    @ObservationIgnored private let folder: URL
    /// 사용자가 끈 목록.
    @ObservationIgnored private let disabled: PrivateFile<[String]>

    init(paths: AppPaths, folder: URL) {
        disabled = PrivateFile(path: paths.disabledFilterLists, paths: paths)
        let off = disabled.read() ?? []
        lists = FilterSource.all.map { FilterList($0, isEnabled: !off.contains($0.id), paths: paths) }
        self.folder = folder
    }

    /// 확장을 켜기 전에, 앱이나 목록이 바뀌었으면 파일을 새로 만든다.
    func prepare() async {
        if let files = await newFiles() { replace(with: files) }
    }

    /// 목록 하나를 쓰거나 쓰지 않는다. 처음 쓰는 것이면 받는다.
    func setList(_ list: FilterList, _ isEnabled: Bool) async {
        list.use(isEnabled)
        let isSaved = disabled.write(lists.filter { !$0.isEnabled }.map(\.source.id))
        await refresh()
        if !isSaved { problem = "목록 설정을 저장하지 못했습니다. 앱을 다시 켜면 돌아갑니다." }
    }

    /// 낡은 목록을 새로 받는다. `force`는 사용자가 버튼을 눌렀을 때고, 모두 받는다. 하나를 받지 못해도 나머지는 받는다.
    /// 겹쳐 돌면 옛 규칙이 새 규칙을 덮을 수 있어 한 번에 하나만 한다.
    func refresh(force: Bool = false) async {
        guard !isUpdating, force || isNeeded() else { return }
        isUpdating = true
        defer { isUpdating = false }
        var tried: Set<String> = []
        // 받고 만드는 동안 켜고 끈 목록이 있으면 다시 한다.
        repeat {
            let due = due(force: force).filter { !tried.contains($0.source.id) }
            tried.formUnion(due.map(\.source.id))
            await withTaskGroup { group in
                for list in due { group.addTask { await list.update() } }
            }
            guard let files = await newFiles() else { return }
            await swap { replace(with: files) }
        } while problem == nil
    }

    private func due(force: Bool) -> [FilterList] {
        let used = lists.filter(\.isEnabled), stale = used.filter(\.isStale)
        if force { return used }
        // 계속 실패하는 목록 때문에 나머지를 매번 다시 받지는 않는다.
        return stale.contains { $0.problem == nil } ? used.filter(\.canJoin) : stale
    }

    /// 앱이나 목록이 바뀌었으면 만들 파일들. 만드는 데 시간이 걸리므로 그대로면 nil이다.
    private func newFiles() async -> [String: Data]? {
        let texts = await Self.read(lists.filter(\.isEnabled).map(\.path)), stamp = await Self.stamp(texts)
        guard (try? String(contentsOf: folder.appending(path: "stamp"), encoding: .utf8)) != stamp else { return nil }
        do {
            var files = try await AdBlock.files(texts)
            files["stamp"] = Data(stamp.utf8)
            return files
        } catch {
            problem = "광고 차단 규칙을 만들지 못했습니다. \(error.localizedDescription)"
            return nil
        }
    }

    /// 다 쓴 뒤에 바꿔치기해, 도중에 실패해도 쓰던 것이 남는다.
    private func replace(with files: [String: Data]) {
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

    @concurrent
    private static func read(_ paths: [String]) async -> [String] { paths.compactMap { try? String(contentsOfFile: $0, encoding: .utf8) } }

    /// 앱과 목록의 내용. 새로 받았어도 내용이 같으면 규칙을 바꾸지 않는다.
    @concurrent
    private static func stamp(_ texts: [String]) async -> String {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "", made = Bundle.main.executableURL.flatMap {
            try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970
        }
        var hash = SHA256()
        for text in texts { hash.update(data: Data(text.utf8)) }
        return "\(build) \(made ?? 0) \(texts.count) \(hash.finalize().map { String(format: "%02x", $0) }.joined())"
    }
}
