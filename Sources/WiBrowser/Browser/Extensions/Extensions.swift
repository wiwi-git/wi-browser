import AppKit
import Observation
import WebKit
import WiProtocol

/// 표준 웹 확장을 추가하고, 켜고, 지운다. 실행은 WebKit이 맡는다. 근거: ADR 0005.
///
/// 사용자가 추가한 확장은 사용자의 탭에서만 돈다. AI가 쓰는 탭의 화면을 바꿔 승인을 속일 수 있기 때문이다.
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
        /// 추가할 때 사용자가 확인한 것. 앱에 든 확장이나 이것을 적기 전에 추가한 확장이면 nil이다.
        fileprivate var granted: ExtensionPackage.Grant?
    }
    /// 추가하기 전에 사용자에게 보여 줄 확장. 본 것과 추가되는 것이 같도록 이미 복사해 둔 것이다.
    struct Candidate: Identifiable {
        let id: String
        let name: String
        let version: String
        let summary: String
        let access: [String]
        fileprivate let granted: ExtensionPackage.Grant
        fileprivate let folder: URL
    }
    private struct Saved: Codable {
        var id: String
        var isEnabled: Bool
        var granted: ExtensionPackage.Grant?
    }

    private(set) var items: [Item] = []
    /// 확장의 버튼을 눌렀을 때 뜨는 창을 화면에 붙인다.
    @ObservationIgnored var showPopup: (NSPopover) -> Void = { _ in }
    @ObservationIgnored weak var data: BrowserData? { didSet { windows.values.forEach { $0.data = data } } }

    let adBlock: AdBlockUpdater
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    @ObservationIgnored private let refreshesByItself: Bool
    @ObservationIgnored private var isStarted = false
    /// 광고 차단의 파일을 바꾼 횟수. 읽는 도중에 바뀌었는지 안다.
    @ObservationIgnored private var swaps = 0
    /// 사용자가 방금 누른 확장과 탭. 이때만 확장의 창을 띄운다.
    @ObservationIgnored private var pressed: (id: String, tab: Tab, date: Date)?
    @ObservationIgnored private let paths: AppPaths
    @ObservationIgnored private let file: PrivateFile<[Saved]>
    @ObservationIgnored private var controllers: [ExtensionSpace: WKWebExtensionController] = [:]
    @ObservationIgnored private var windows: [ExtensionSpace: ExtensionWindow] = [:]
    @ObservationIgnored private var contexts: [String: [ExtensionSpace: WKWebExtensionContext]] = [:]
    private var root: URL { URL(filePath: paths.extensions) }

    /// 테스트에서는 광고 목록을 스스로 받지 않는다.
    init(paths: AppPaths, refreshesByItself: Bool? = nil) {
        self.paths = paths
        self.refreshesByItself = refreshesByItself ?? !paths.isTest
        adBlock = AdBlockUpdater(paths: paths, folder: URL(filePath: paths.extensions).appending(path: AdBlock.id, directoryHint: .isDirectory))
        file = PrivateFile(path: paths.extensionList, paths: paths)
        super.init()
        adBlock.isNeeded = { [weak self] in self?.items.contains { $0.isBuiltIn && $0.isEnabled } == true }
        adBlock.swap = { [weak self] replace in
            guard let self else { return }
            unload(AdBlock.id)
            replace()
            swaps += 1
            await load(AdBlock.id)
        }
    }

    /// 웹뷰를 만들기 전에 불러야 한다.
    func install(in configuration: WKWebViewConfiguration, _ space: ExtensionSpace) {
        let storage = space.storage(paths), page = storage.webViewConfiguration ?? WKWebViewConfiguration()
        page.applicationNameForUserAgent = configuration.applicationNameForUserAgent
        storage.webViewConfiguration = page
        // 확장도 그 프로필의 로그인을 쓴다. 정하지 않으면 앱의 탭과 상관없는 저장소를 본다.
        storage.defaultWebsiteDataStore = configuration.websiteDataStore
        let controller = WKWebExtensionController(configuration: storage)
        controller.delegate = self
        controllers[space] = controller
        windows[space] = ExtensionWindow(space)
        configuration.webExtensionController = controller
    }

    // MARK: 시작과 저장

    /// 저장된 확장을 켠다. 첫 페이지의 광고도 막으려면 탭을 열기 전에 불러야 한다.
    /// 확장 하나가 멈춰도 탭과 AI까지 막지 않도록 `limit`이 지나면 돌아오고, 남은 것은 뒤에서 마저 켠다.
    func start(within limit: Duration) async {
        let (finished, signal) = AsyncStream.makeStream(of: Void.self)
        Task {
            await start()
            signal.finish()
        }
        Task {
            try? await Task.sleep(for: limit)
            signal.finish()
        }
        for await _ in finished {}
    }

    func start() async {
        guard !isStarted else { return }
        isStarted = true
        var saved = file.read() ?? []
        if !saved.contains(where: { $0.id == AdBlock.id }) { saved.insert(Saved(id: AdBlock.id, isEnabled: true), at: 0) }
        // 기다리는 동안 추가한 확장이 지난 목록을 덮어쓰지 않도록 먼저 채운다.
        items = saved.map { Item(id: $0.id, name: "확장 프로그램", isEnabled: $0.isEnabled, granted: $0.granted) } + items
        cleanFolder()
        await adBlock.prepare()
        for (space, window) in windows {
            controllers[space]?.didOpenWindow(window)
            controllers[space]?.didFocusWindow(window)
        }
        for id in items.map(\.id) { await load(id) }
        guard refreshesByItself else { return }
        refreshing = Task { [weak self] in
            while !Task.isCancelled {
                await self?.adBlock.refresh()
                try? await Task.sleep(for: .seconds(6 * 3600))
            }
        }
    }

    private func save() throws {
        guard file.write(items.map { Saved(id: $0.id, isEnabled: $0.isEnabled, granted: $0.granted) }) else {
            throw ExtensionProblem("확장 목록을 저장하지 못했습니다. 디스크의 남은 공간을 확인하세요.")
        }
    }
    private func folder(_ id: String) -> URL { root.appending(path: id, directoryHint: .isDirectory) }
    private func update(_ id: String, _ change: (inout Item) -> Void) {
        if let index = items.firstIndex(where: { $0.id == id }) { change(&items[index]) }
    }

    // MARK: 켜고 끄기

    private func load(_ id: String) async {
        let swaps = swaps
        do {
            let found = try await WKWebExtension(resourceBaseURL: folder(id))
            // 읽는 동안 파일을 바꿨으면 바꾼 쪽이 새 파일로 다시 켠다.
            guard id != AdBlock.id || swaps == self.swaps else { return }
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
            for space in item.isBuiltIn ? ExtensionSpace.allCases : [.personal] {
                guard let controller = controllers[space] else { continue }
                let context = WKWebExtensionContext(for: found)
                // 재실행해도 확장의 설정이 이어지게 한다.
                context.uniqueIdentifier = id
                // 테스트의 저장하지 않는 프로필을 WebKit은 시크릿 창으로 본다.
                context.hasAccessToPrivateData = paths.isTest
                // 추가할 때 사용자가 확인한 것만 허용한다. 파일이 바뀌어 더 요구하거나 나중에 요구하는 것은 거절된다.
                let asked = ExtensionPackage.Grant(found), granted = item.granted ?? asked
                for permission in ExtensionPackage.permissions(found) where granted.permissions.contains(permission.rawValue) {
                    context.setPermissionStatus(.grantedExplicitly, for: permission)
                }
                for pattern in found.allRequestedMatchPatterns where granted.sites.contains(pattern.string) {
                    context.setPermissionStatus(.grantedExplicitly, for: pattern)
                }
                try controller.load(context)
                contexts[id]?[space] = context
            }
        } catch {
            guard id != AdBlock.id || swaps == self.swaps else { return }
            unload(id)
            update(id) { $0.loadError = error.localizedDescription }
        }
    }

    private func unload(_ id: String) {
        for (space, context) in contexts.removeValue(forKey: id) ?? [:] { try? controllers[space]?.unload(context) }
    }

    /// 이미 열린 페이지에는 새로고침해야 적용된다.
    func setEnabled(_ id: String, _ isEnabled: Bool) async throws {
        update(id) { $0.isEnabled = isEnabled }
        do { try save() } catch {
            update(id) { $0.isEnabled = !isEnabled }
            throw error
        }
        if isEnabled { await load(id) } else { unload(id) }
        if id == AdBlock.id, isEnabled, refreshesByItself { Task { await adBlock.refresh() } }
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
                summary: found.displayDescription ?? "", access: ExtensionPackage.access(found),
                granted: ExtensionPackage.Grant(found), folder: folder)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    /// 확인하는 중에 앱이 꺼져 남은 것을 치운다. 목록이 깨져 이름을 잃은 확장은 꺼진 채로 되살려, 사용자가 다시 켜거나 지울 수 있게 한다.
    private func cleanFolder() {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] {
            if name.hasPrefix("staging-") {
                try? FileManager.default.removeItem(at: root.appending(path: name))
            } else if UUID(uuidString: name) != nil, !items.contains(where: { $0.id == name }) {
                items.append(Item(id: name, name: "확장 프로그램", isEnabled: false))
            }
        }
    }

    func add(_ candidate: Candidate) async throws {
        defer { discard(candidate) }
        try FileManager.default.moveItem(at: candidate.folder, to: folder(candidate.id))
        items.append(Item(id: candidate.id, name: candidate.name, isEnabled: true, granted: candidate.granted))
        do { try save() } catch {
            items.removeAll { $0.id == candidate.id }
            try? FileManager.default.removeItem(at: folder(candidate.id))
            throw error
        }
        await load(candidate.id)
    }

    func discard(_ candidate: Candidate) {
        try? FileManager.default.removeItem(at: root.appending(path: "staging-" + candidate.id))
    }

    /// 확장과, 확장이 저장한 설정을 지운다.
    func remove(_ id: String) async throws {
        guard id != AdBlock.id, let item = items.first(where: { $0.id == id }) else { return }
        unload(id)
        // 꺼져 있던 확장도 지워야 하므로 돌고 있는 것이 아니라 저장된 기록에서 찾는다.
        let types = WKWebExtensionController.allExtensionDataTypes
        if let controller = controllers[.personal] {
            let records = await controller.dataRecords(ofTypes: types).filter { $0.uniqueIdentifier == id }
            await controller.removeData(ofTypes: types, from: records)
        }
        // 지우지 못하면 목록에 남겨 다시 지울 수 있게 한다.
        if FileManager.default.fileExists(atPath: folder(id).path) { try FileManager.default.removeItem(at: folder(id)) }
        items.removeAll { $0.id == item.id }
        try save()
    }

    // MARK: 버튼과 설정

    func canRun(_ id: String, in tab: Tab?) -> Bool { tab.flatMap { contexts[id]?[$0.extensionSpace] } != nil }

    /// 툴바에서 고른 확장의 버튼을 누른 것으로 한다.
    func run(_ id: String, in tab: Tab) {
        pressed = (id, tab, .now)
        contexts[id]?[tab.extensionSpace]?.performAction(for: windows[tab.extensionSpace]?.handle(tab))
    }

    func openOptions(_ id: String) {
        guard let context = contexts[id]?[.personal], let url = context.optionsPageURL else { return }
        open(url, context, select: true)
    }

    @discardableResult
    private func open(_ url: URL, _ context: WKWebExtensionContext, select: Bool) -> Tab? {
        // 확장이 자기 페이지와 웹 주소만 열게 한다.
        if url.scheme == context.baseURL.scheme, url.host() == context.baseURL.host() {
            return context.webViewConfiguration.flatMap { data?.front?.openExtensionPage(url, $0, select: select) }
        }
        guard url.recordable != nil else { return nil }
        return data?.front?.open(url, select: select)
    }

    // MARK: 탭의 변화

    func didOpen(_ tab: Tab) { notify(tab) { $0.didOpenTab($1) } }
    func didClose(_ tab: Tab) {
        notify(tab) { $0.didCloseTab($1, windowIsClosing: false) }
        windows[tab.extensionSpace]?.forget(tab)
    }
    func didSelect(_ tab: Tab) { notify(tab) { $0.didActivateTab($1, previousActiveTab: nil) } }
    func index(of tab: Tab) -> Int { windows[tab.extensionSpace]?.tabs.firstIndex { $0 === tab } ?? NSNotFound }
    func didMove(_ tab: Tab, from index: Int) {
        if index != NSNotFound, index != self.index(of: tab) { notify(tab) { $0.didMoveTab($1, from: index, in: windows[tab.extensionSpace]) } }
    }
    /// 바뀐 것만 알린다. 그대로인 값을 알리면 확장이 같은 페이지를 여러 번 다룬다.
    func didChange(_ tab: Tab) {
        notify(tab) {
            let changed = $1.takeChanges()
            if !changed.isEmpty { $0.didChangeTabProperties(changed, for: $1) }
        }
    }

    private func notify(_ tab: Tab, _ body: (WKWebExtensionController, ExtensionTab) -> Void) {
        guard let controller = controllers[tab.extensionSpace], let handle = windows[tab.extensionSpace]?.handle(tab) else { return }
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
        // 확장이 스스로 띄우면 승인을 묻는 화면을 가리거나 흉내 낼 수 있다. 사용자가 누른 것에만 한 번 답한다.
        guard let pressed, pressed.id == context.uniqueIdentifier, pressed.tab === data?.front?.selected, Date.now.timeIntervalSince(pressed.date) < 10 else {
            // 준비해 둔 창을 버리지 않으면 WebKit은 떠 있는 것으로 알고 다음 누름을 무시할 수 있다.
            action.closePopup()
            throw ExtensionProblem("사용자가 버튼을 누를 때만 창을 띄울 수 있습니다.")
        }
        self.pressed = nil
        if let popover = action.popupPopover { showPopup(popover) }
    }
}
