import AppKit
import Observation
import WebKit
import WiProtocol

/// 표준 웹 확장을 추가하고, 켜고, 지운다. 실행은 WebKit이 맡는다. 근거: ADR 0005.
///
/// 사용자가 추가한 확장은 사용자의 탭에서만 돈다. AI 탭의 화면을 바꿔 승인을 속일 수 있기 때문이다.
@MainActor @Observable
final class Extensions: NSObject {
    struct Item: Identifiable {
        let id: String
        var name: String
        var version = ""
        var summary = ""
        var icon: NSImage?
        var isEnabled: Bool
        var hasOptions = false
        var loadError: String?
        var isBuiltIn: Bool { id == AdBlock.id }
    }
    /// 추가하기 전에 사용자에게 보여 줄 확장. 본 것과 추가되는 것이 같도록 이미 복사해 둔 것이다.
    struct Candidate: Identifiable {
        let id: String
        let name: String
        let version: String
        let summary: String
        let access: [String]
        fileprivate let folder: URL
    }
    private struct Saved: Codable {
        var id: String
        var isEnabled: Bool
    }

    private(set) var items: [Item] = []
    /// 확장의 버튼을 눌렀을 때 뜨는 창을 화면에 붙인다.
    @ObservationIgnored var showPopup: (NSPopover) -> Void = { _ in }
    @ObservationIgnored weak var store: TabStore? { didSet { windows.values.forEach { $0.store = store } } }

    let filters: [FilterList]
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    @ObservationIgnored private let paths: AppPaths
    @ObservationIgnored private let file: PrivateFile<[Saved]>
    @ObservationIgnored private var controllers: [Profile: WKWebExtensionController] = [:]
    @ObservationIgnored private var windows: [Profile: ExtensionWindow] = [:]
    @ObservationIgnored private var contexts: [String: [Profile: WKWebExtensionContext]] = [:]
    private var root: URL { URL(filePath: paths.extensions) }

    init(paths: AppPaths) {
        self.paths = paths
        filters = FilterSource.all.map { FilterList($0, paths: paths) }
        file = PrivateFile(path: paths.extensions + ".json", paths: paths)
        super.init()
        for profile in [Profile.personal, .ai] {
            let controller = WKWebExtensionController(configuration: profile.extensionStorage(paths))
            controller.delegate = self
            controllers[profile] = controller
            windows[profile] = ExtensionWindow(profile)
        }
    }

    /// 웹뷰를 만들기 전에 불러야 한다.
    func install(in configuration: WKWebViewConfiguration, _ profile: Profile) {
        configuration.webExtensionController = controllers[profile]
    }

    // MARK: 시작과 저장

    /// 저장된 확장을 켠다. 첫 페이지의 광고도 막으려면 탭을 열기 전에 불러야 한다.
    func start() async {
        var saved = file.read() ?? []
        if !saved.contains(where: { $0.id == AdBlock.id }) { saved.insert(Saved(id: AdBlock.id, isEnabled: true), at: 0) }
        // 목록을 바꾸는 데 시간이 걸리므로, 앱도 목록도 그대로면 지난번에 만든 것을 쓴다.
        if (try? String(contentsOf: stampFile, encoding: .utf8)) != stamp { await rebuildAdBlock() }
        items = saved.map { Item(id: $0.id, name: "확장 프로그램", isEnabled: $0.isEnabled) }
        for (profile, window) in windows {
            controllers[profile]?.didOpenWindow(window)
            controllers[profile]?.didFocusWindow(window)
        }
        for id in items.map(\.id) { await load(id) }
        guard !paths.isTest else { return }
        refreshing = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshFilters()
                try? await Task.sleep(for: .seconds(6 * 3600))
            }
        }
    }

    // MARK: 광고 목록

    private var stampFile: URL { folder(AdBlock.id).appending(path: "stamp") }
    private var stamp: String {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "", made = Bundle.main.executableURL.flatMap {
            try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate?.timeIntervalSince1970
        }
        return "\(build) \(made ?? 0) \(filters.map { $0.date?.timeIntervalSince1970 ?? 0 })"
    }

    private func rebuildAdBlock() async {
        do {
            let files = try await AdBlock.files(filters.compactMap { try? String(contentsOfFile: $0.path, encoding: .utf8) })
            let isLoaded = contexts[AdBlock.id] != nil
            unload(AdBlock.id)
            try AdBlock.write(files, to: folder(AdBlock.id))
            try stamp.write(to: stampFile, atomically: true, encoding: .utf8)
            if isLoaded { await load(AdBlock.id) }
        } catch {
            NSLog("광고 차단 확장을 쓰지 못했습니다: \(error)")
        }
    }

    /// 광고 차단이 켜져 있고 목록이 낡았으면 새로 받는다. `force`는 사용자가 버튼을 눌렀을 때다.
    func refreshFilters(force: Bool = false) async {
        guard force || items.contains(where: { $0.id == AdBlock.id && $0.isEnabled }) else { return }
        var isChanged = false
        for list in filters where force || list.isStale { if await list.update() { isChanged = true } }
        if isChanged { await rebuildAdBlock() }
    }

    private func save() { file.write(items.map { Saved(id: $0.id, isEnabled: $0.isEnabled) }) }
    private func folder(_ id: String) -> URL { root.appending(path: id, directoryHint: .isDirectory) }
    private func update(_ id: String, _ change: (inout Item) -> Void) {
        if let index = items.firstIndex(where: { $0.id == id }) { change(&items[index]) }
    }

    // MARK: 켜고 끄기

    private func load(_ id: String) async {
        do {
            let found = try await WKWebExtension(resourceBaseURL: folder(id))
            guard let item = items.first(where: { $0.id == id }) else { return }
            update(id) {
                $0.name = found.displayName ?? "이름 없는 확장"
                $0.version = found.displayVersion ?? ""
                $0.summary = found.displayDescription ?? ""
                $0.icon = found.icon(for: CGSize(width: 32, height: 32))
                $0.hasOptions = found.hasOptionsPage
                $0.loadError = nil
            }
            guard item.isEnabled, contexts[id] == nil else { return }
            contexts[id] = [:]
            for profile in item.isBuiltIn ? [Profile.personal, .ai] : [.personal] {
                let context = WKWebExtensionContext(for: found)
                // 재실행해도 확장의 설정이 이어지게 한다.
                context.uniqueIdentifier = id
                // 테스트의 저장하지 않는 프로필을 WebKit은 시크릿 창으로 본다.
                context.hasAccessToPrivateData = paths.isTest
                // 추가할 때 사용자가 확인한 것만 허용한다. 나중에 더 요구하는 것은 거절된다.
                for permission in found.requestedPermissions { context.setPermissionStatus(.grantedExplicitly, for: permission) }
                for pattern in found.allRequestedMatchPatterns { context.setPermissionStatus(.grantedExplicitly, for: pattern) }
                try controllers[profile]?.load(context)
                contexts[id]?[profile] = context
            }
        } catch {
            unload(id)
            update(id) { $0.loadError = error.localizedDescription }
        }
    }

    private func unload(_ id: String) {
        for (profile, context) in contexts.removeValue(forKey: id) ?? [:] { try? controllers[profile]?.unload(context) }
    }

    /// 이미 열린 페이지에는 새로고침해야 적용된다.
    func setEnabled(_ id: String, _ isEnabled: Bool) async {
        update(id) { $0.isEnabled = isEnabled }
        save()
        if isEnabled { await load(id) } else { unload(id) }
        if id == AdBlock.id, isEnabled, !paths.isTest { Task { await refreshFilters() } }
    }

    // MARK: 추가와 삭제

    /// 폴더나 zip을 복사해 읽는다. 아직 켜지 않는다.
    func prepare(_ source: URL) async throws -> Candidate {
        let id = UUID().uuidString, staging = root.appending(path: "staging-" + id, directoryHint: .isDirectory)
        do {
            try paths.prepare()
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let folder = try await ExtensionPackage.copy(source, to: staging)
            let found = try await WKWebExtension(resourceBaseURL: folder)
            return Candidate(
                id: id, name: found.displayName ?? "이름 없는 확장", version: found.displayVersion ?? "",
                summary: found.displayDescription ?? "", access: ExtensionPackage.access(found), folder: folder)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    func add(_ candidate: Candidate) async throws {
        try FileManager.default.moveItem(at: candidate.folder, to: folder(candidate.id))
        discard(candidate)
        items.append(Item(id: candidate.id, name: candidate.name, isEnabled: true))
        save()
        await load(candidate.id)
    }

    func discard(_ candidate: Candidate) {
        try? FileManager.default.removeItem(at: root.appending(path: "staging-" + candidate.id))
    }

    /// 확장과, 확장이 저장한 설정을 지운다.
    func remove(_ id: String) async {
        guard id != AdBlock.id, let item = items.first(where: { $0.id == id }) else { return }
        for (profile, context) in contexts[id] ?? [:] {
            guard let controller = controllers[profile] else { continue }
            let types = WKWebExtensionController.allExtensionDataTypes
            if let record = await controller.dataRecord(ofTypes: types, for: context) { await controller.removeData(ofTypes: types, from: [record]) }
        }
        unload(id)
        items.removeAll { $0.id == item.id }
        save()
        try? FileManager.default.removeItem(at: folder(id))
    }

    // MARK: 버튼과 설정

    func canRun(_ id: String, in tab: Tab?) -> Bool { tab.flatMap { contexts[id]?[$0.profile] } != nil }

    /// 툴바에서 고른 확장의 버튼을 누른 것으로 한다.
    func run(_ id: String, in tab: Tab) {
        contexts[id]?[tab.profile]?.performAction(for: windows[tab.profile]?.handle(tab))
    }

    func openOptions(_ id: String) {
        guard let context = contexts[id]?[.personal], let url = context.optionsPageURL else { return }
        open(url, context, select: true)
    }

    @discardableResult
    private func open(_ url: URL, _ context: WKWebExtensionContext, select: Bool) -> Tab? {
        // 확장이 자기 페이지와 웹 주소만 열게 한다.
        if url.scheme == context.baseURL.scheme, url.host() == context.baseURL.host() {
            return context.webViewConfiguration.flatMap { store?.openExtensionPage(url, $0) }
        }
        guard url.recordable != nil else { return nil }
        return store?.open(url, select: select)
    }

    // MARK: 탭의 변화

    func didOpen(_ tab: Tab) { notify(tab) { $0.didOpenTab($1) } }
    func didClose(_ tab: Tab) {
        notify(tab) { $0.didCloseTab($1, windowIsClosing: false) }
        windows[tab.profile]?.forget(tab)
    }
    func didSelect(_ tab: Tab) { notify(tab) { $0.didActivateTab($1, previousActiveTab: nil) } }
    func didChange(_ tab: Tab) { notify(tab) { $0.didChangeTabProperties([.URL, .title, .loading], for: $1) } }

    private func notify(_ tab: Tab, _ body: (WKWebExtensionController, ExtensionTab) -> Void) {
        guard let controller = controllers[tab.profile], let handle = windows[tab.profile]?.handle(tab) else { return }
        body(controller, handle)
    }
}

// MARK: - 확장이 앱에 부탁하는 일

extension Extensions: WKWebExtensionControllerDelegate {
    private func window(_ controller: WKWebExtensionController) -> ExtensionWindow? {
        controllers.first { $0.value === controller }.flatMap { windows[$0.key] }
    }

    func webExtensionController(_ controller: WKWebExtensionController, openWindowsFor context: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        window(controller).map { [$0] } ?? []
    }
    func webExtensionController(_ controller: WKWebExtensionController, focusedWindowFor context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        window(controller)
    }

    func webExtensionController(
        _ controller: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration, for context: WKWebExtensionContext
    ) async throws -> (any WKWebExtensionTab)? {
        guard controller === controllers[.personal], let url = configuration.url else { return nil }
        return open(url, context, select: configuration.shouldBeActive).flatMap { windows[.personal]?.handle($0) }
    }

    func webExtensionController(_ controller: WKWebExtensionController, openOptionsPageFor context: WKWebExtensionContext) async throws {
        if let url = context.optionsPageURL { open(url, context, select: true) }
    }

    func webExtensionController(
        _ controller: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action, for context: WKWebExtensionContext
    ) async throws {
        if let popover = action.popupPopover { showPopup(popover) }
    }
}
