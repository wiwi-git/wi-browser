import Foundation
import Observation
import WebKit
import WiProtocol

/// 창이 몇 개든 앱에 하나씩 있는 것. 기록, 설정, 로그인, 확장, 그리고 탭의 저장을 맡는다. 창마다 다른 것은 `TabStore`에 있다.
@MainActor @Observable
final class BrowserData {
    let paths: AppPaths
    let preferences: Preferences
    let downloads: Downloads
    let history: History
    let bookmarks: Bookmarks
    let readAloud: ReadAloud
    let reader: Reader
    let captions: LiveCaptions
    let floatingVideo = FloatingVideo()
    let extensions: Extensions
    @ObservationIgnored let siteZoom: SiteZoom
    @ObservationIgnored let certificates = CertificateExceptions()
    @ObservationIgnored let configurations: [Profile: WKWebViewConfiguration]
    /// 사용자가 AI에게 넘긴 탭. 개인 로그인은 그대로 쓰고, 읽기 스크립트를 넣는다.
    @ObservationIgnored let givenConfiguration: WKWebViewConfiguration
    var closed = ClosedTabs()

    private struct Entry { weak var store: TabStore? }
    /// 창을 연 차례. 저장소는 창이 갖고 있고, 여기서는 가리키기만 한다.
    private var entries: [Entry] = []
    private var stores: [TabStore] { entries.compactMap(\.store) }
    @ObservationIgnored private weak var lastUsed: TabStore?
    @ObservationIgnored private var nextID = 1
    @ObservationIgnored private var isRestored = false
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private let archive: PrivateFile<SavedTabs>

    init(paths: AppPaths) {
        self.paths = paths
        let preferences = Preferences(paths: paths)
        self.preferences = preferences
        downloads = Downloads(folder: paths.downloads) { preferences.values.downloadFolder }
        history = History(paths: paths)
        bookmarks = Bookmarks(paths: paths)
        readAloud = ReadAloud(paths: paths)
        reader = Reader(paths: paths)
        captions = LiveCaptions(paths: paths)
        siteZoom = SiteZoom(paths: paths, preferences: preferences)
        archive = PrivateFile(path: paths.tabs, paths: paths)
        extensions = Extensions(paths: paths)
        let personal = Profile.personal.configuration(paths), ai = Profile.ai.configuration(paths)
        configurations = [.personal: personal, .ai: ai]
        givenConfiguration = personal.copy() as! WKWebViewConfiguration
        extensions.install(in: personal, .personal)
        extensions.install(in: ai, .ai)
        captions.player = { [weak self] in
            let tabs = self?.allTabs ?? []
            return (tabs.lazy.compactMap(\.webView.soundProcess).first, tabs.contains(where: \.isPlayingSound))
        }
        // 넘긴 탭에서는 AI 탭처럼 광고 차단만 돈다. 스크립트를 담는 곳도 나눠 개인 탭에 섞이지 않게 한다.
        extensions.install(in: givenConfiguration, .given)
        givenConfiguration.userContentController = WKUserContentController()
        givenConfiguration.preferences = personal.preferences.copy() as! WKPreferences
        givenConfiguration.preferences.allowFloatingVideo(false)
        givenConfiguration.preferences.inactiveSchedulingPolicy = .none
        // 읽기 스크립트는 AI가 쓰는 탭에만 넣는다. 개인 탭에는 넣지 않는다.
        for configuration in [ai, givenConfiguration] {
            PageBridge { [weak self] webView in self?.allTabs.first { $0.webView === webView }?.page }.install(in: configuration)
        }
        extensions.data = self
    }

    // MARK: 창

    /// 모든 창의 탭.
    var allTabs: [Tab] { stores.flatMap(\.tabs) }
    /// 사용자가 마지막으로 쓴 창. 정해지지 않았으면 첫 창이다.
    var front: TabStore? { lastUsed ?? stores.first }

    func join(_ store: TabStore) { entries.append(Entry(store: store)) }
    /// 창을 닫았다.
    func leave(_ store: TabStore) { entries.removeAll { $0.store == nil || $0.store === store } }

    func becomeFront(_ store: TabStore) {
        guard front !== store else { return }
        lastUsed = store
        if let selected = store.selected { extensions.didSelect(selected) }
    }

    /// 탭의 번호는 모든 창에서 겹치지 않는다. AI가 이 번호로 탭을 가리킨다.
    func takeID() -> Int {
        defer { nextID += 1 }
        return nextID
    }

    // MARK: 기록과 설정

    /// 방문 기록이 비어도 확대 기록과 닫은 탭은 있을 수 있다.
    var hasTraces: Bool { !history.visits.isEmpty || !siteZoom.isEmpty || !closed.isEmpty }
    /// 방문 기록과, 간 곳이 드러나는 확대 기록을 함께 지운다.
    func clearHistory() {
        history.removeAll()
        siteZoom.removeAll()
        closed.removeAll()
    }
    /// 한 페이지의 기록을 지운다. 닫은 탭으로도 다시 열리지 않게 한다.
    func forget(_ url: URL) {
        history.remove(url)
        closed.forget(url)
    }
    /// 사이트가 이 맥에 남긴 쿠키와 저장 공간을 지운다. 로그인도 풀린다.
    func clearSites(_ profile: Profile) async {
        await configurations[profile]?.websiteDataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }
    func setZoom(_ zoom: Double) {
        preferences.set(\.zoom, zoom)
        siteZoom.refresh(allTabs)
        reader.refresh(allTabs)
    }

    /// 사용자의 탭이 새 주소를 다 열었으면 방문 기록에 남긴다. 문서를 새로 열지 않고 주소만 바꾸는 사이트도 남는다.
    func recordVisit(_ tab: Tab) {
        let webView = tab.webView
        guard !webView.isLoading, let url = webView.url, tab.rules.belongsToUser, tab.loadError == nil else { return }
        if tab.recordedURL == url { return history.retitle(url, webView.title ?? "") }
        tab.recordedURL = url
        // 끈 동안 본 페이지가 다시 켠 뒤에 남지 않게, 지나간 것으로 적어 둔다.
        guard preferences.values.keepsHistory else { return }
        history.record(url, title: webView.title ?? "")
    }

    // MARK: 탭의 저장

    /// 지난번에 저장한 탭. 한 번 읽고 나야 저장을 시작한다. 그 전에 저장하면 지난 탭을 잃는다.
    func takeSavedTabs() -> SavedTabs? {
        isRestored = true
        return archive.read()
    }

    /// 모든 창의 탭을 함께 저장한다. 다시 켜면 한 창에 모인다.
    /// 사용자가 보던 탭만 저장한다. AI의 탭은 연결이 끝나면 이어서 쓸 주인이 없다. AI에게 넘긴 탭은 다시 켜면 돌아온다.
    func save() {
        saving?.cancel()
        saving = nil
        guard isRestored else { return }
        // 확장의 페이지는 주소가 켤 때마다 바뀌어 다시 열 수 없다.
        let mine = allTabs.filter { $0.rules.isUsersTab && !$0.usesExtensionConfiguration }, selected = front?.selected
        archive.write(SavedTabs(tabs: mine.map(\.saved), selected: mine.firstIndex { $0 === selected } ?? 0, groups: stores.flatMap(\.groups).map(\.saved)))
        history.save()
    }

    func saveSoon() {
        guard saving == nil else { return }
        saving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { self?.save() }
        }
    }
}
