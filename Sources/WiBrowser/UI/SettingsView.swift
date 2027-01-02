import SwiftUI

/// 설정의 갈래. 왼쪽 목록에 묶음별로 보인다.
enum SettingsPage: String, CaseIterable, Identifiable {
    case general = "일반", appearance = "화면", search = "검색", downloads = "다운로드", reading = "읽기와 자막"
    case connections = "AI 앱 연결", permissions = "AI 권한"
    case privacy = "방문 기록과 쿠키", security = "보안 업데이트"
    case extensions = "확장 프로그램", shortcuts = "단축키", about = "정보"

    static let groups: [(title: String, pages: [Self])] = [
        ("기본", [.general, .appearance, .search, .downloads, .reading]),
        ("AI", [.connections, .permissions]),
        ("개인정보와 보안", [.privacy, .security]),
        ("그 밖에", [.extensions, .shortcuts, .about]),
    ]
    var id: Self { self }
    var icon: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "circle.lefthalf.filled"
        case .search: "magnifyingglass"
        case .downloads: "arrow.down.circle"
        case .reading: "captions.bubble"
        case .connections: "link"
        case .permissions: "checkmark.shield"
        case .privacy: "hand.raised"
        case .security: "lock.shield"
        case .extensions: "puzzlepiece.extension"
        case .shortcuts: "keyboard"
        case .about: "info.circle"
        }
    }
    var summary: String {
        switch self {
        case .general: "기본 브라우저와 켤 때 할 일"
        case .appearance: "밝기와 페이지 크기"
        case .search: "검색할 곳과 주소창의 제안"
        case .downloads: "받은 파일을 둘 곳"
        case .reading: "소리로 읽기, 본문 크게 보기, 자막"
        case .connections: "Claude와 Codex가 이 브라우저를 쓰게 하기"
        case .permissions: "사이트마다 AI가 할 수 있는 일"
        case .privacy: "이 맥에 남는 기록"
        case .security: "macOS와 Safari의 밀린 업데이트"
        case .extensions: "광고 차단과 추가한 확장"
        case .shortcuts: "메뉴에 있는 모든 단축키"
        case .about: "이 앱의 버전"
        }
    }
}

struct SettingsView: View {
    @Bindable var browser: BrowserWindow
    /// 확장을 더하거나 지우는 동안에는 다른 곳으로 가지 않는다.
    @State private var isBusy = false
    private var page: SettingsPage { browser.settingsPage }
    private static let unsaved = "설정을 저장하지 못했습니다. 디스크의 남은 공간을 확인하세요."
    private var isUnsaved: Bool {
        let store = browser.store
        return store.preferences.isUnsaved || store.readAloud.isUnsaved || store.reader.isUnsaved || store.captions.isUnsaved
    }

    var body: some View {
        HStack(spacing: 0) {
            List(selection: .init(get: { page }, set: { if let new = $0 { browser.settingsPage = new } })) {
                ForEach(SettingsPage.groups, id: \.title) { group in
                    Section(group.title) { ForEach(group.pages) { Label($0.rawValue, systemImage: $0.icon).tag($0) } }
                }
            }
            .listStyle(.sidebar).scrollContentBackground(.hidden).scrollIndicators(.never)
            .environment(\.sidebarRowSize, .medium).frame(width: 190).disabled(isBusy)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(page.rawValue).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text(page.summary).foregroundStyle(.secondary)
                }.padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 6)
                content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                HStack {
                    if isUnsaved {
                        Text(Self.unsaved).font(.callout).foregroundStyle(.red)
                    }
                    Spacer()
                    Button("닫기") { browser.showsSettings = false }.keyboardShortcut(.cancelAction).disabled(isBusy)
                }.padding(.horizontal, 20).padding(.vertical, 14)
            }
        }
        .frame(width: 760, height: 600)
        .toggleStyle(.switch)
        .onChange(of: isUnsaved) { if isUnsaved { Announcer.say(Self.unsaved) } }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .general: GeneralSettings(browser: browser)
        case .appearance: AppearanceSettings(browser: browser)
        case .search: SearchSettings(preferences: browser.store.preferences)
        case .downloads: DownloadSettings(store: browser.store)
        case .reading: ReadingSettings(browser: browser)
        case .connections: ScrollView { ConnectionsView(connections: browser.connections).padding(20) }
        case .permissions: PermissionSettings(browser: browser)
        case .privacy: PrivacySettings(browser: browser)
        case .security: SecuritySettings(security: browser.security)
        case .extensions: ExtensionsView(browser: browser, isBusy: $isBusy).padding(.horizontal, 20).padding(.top, 8)
        case .shortcuts: ShortcutList()
        case .about: AboutPage()
        }
    }
}

extension Preferences {
    /// 바꾸면 바로 저장한다.
    func binding<Value>(_ key: WritableKeyPath<Values, Value>) -> Binding<Value> { .init(get: { self.values[keyPath: key] }, set: { self.set(key, $0) }) }
}

private struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

private struct GeneralSettings: View {
    let browser: BrowserWindow
    private var isDefault: Bool { browser.defaultBrowser.isDefault }

    var body: some View {
        Form {
            Section("기본 브라우저") {
                LabeledContent {
                    if !isDefault { Button("기본 브라우저로 설정") { browser.becomeDefault() }.disabled(!browser.defaultBrowser.isSupported || browser.defaultBrowser.isAsking) }
                } label: {
                    Label(isDefault ? "다른 앱의 링크를 wi browser가 엽니다" : "다른 앱의 링크를 다른 브라우저가 엽니다", systemImage: isDefault ? "checkmark.circle.fill" : "circle")
                }
                if let notice = browser.defaultAnswer, notice == browser.notice { Note(notice.text) }
                if !browser.defaultBrowser.isSupported { Note("개발용 앱은 기본 브라우저로 쓸 수 없습니다. 설치한 앱에서 바꿔 주세요.") }
            }
            Section("켤 때") {
                Picker("처음 보일 것", selection: browser.store.preferences.binding(\.startsFresh)) {
                    Text("지난번에 열어 둔 탭").tag(false)
                    Text("새 탭").tag(true)
                }.pickerStyle(.radioGroup)
                Note("새 탭으로 시작해도 고정한 탭은 남습니다. 나머지는 “닫은 탭 다시 열기”(⇧⌘T)로 앱을 끄기 전까지 되살릴 수 있습니다.")
            }
        }
        .formStyle(.grouped)
        .onAppear { browser.defaultBrowser.refresh() }
    }
}

private struct AppearanceSettings: View {
    let browser: BrowserWindow
    private var preferences: Preferences { browser.store.preferences }

    var body: some View {
        Form {
            Section("밝기") {
                Picker("모양", selection: .init(get: { preferences.values.appearance }, set: browser.setAppearance)) {
                    ForEach(Preferences.Appearance.allCases) { Text(label($0)).tag($0) }
                }.pickerStyle(.segmented)
                Note("밝기를 지원하는 웹사이트도 함께 바뀝니다.")
            }
            Section("페이지 크기") {
                Picker("기본 확대", selection: .init(get: { preferences.values.zoom }, set: browser.store.data.setZoom)) {
                    ForEach(Preferences.zooms, id: \.self) { Text($0, format: .percent).tag($0) }
                }
                Note("보면서 ⌘+와 ⌘-로 바꾼 사이트는 그 크기를 따로 기억합니다. ⌘0을 누르면 기본 확대로 돌아옵니다.")
            }
        }.formStyle(.grouped)
    }
    private func label(_ appearance: Preferences.Appearance) -> String {
        switch appearance {
        case .system: "맥 설정 따르기"
        case .light: "밝게"
        case .dark: "어둡게"
        }
    }
}

private struct SearchSettings: View {
    let preferences: Preferences

    var body: some View {
        Form {
            Section("검색 엔진") {
                Picker("찾을 곳", selection: preferences.binding(\.search)) { ForEach(SearchEngine.allCases) { Text($0.name).tag($0) } }
                Note("주소창과 새 탭에 주소가 아닌 말을 쓰면 여기에서 찾습니다. 북마크의 키워드나 이름과 똑같으면 그 북마크로 갑니다. 그래도 검색하려면 앞에 ?를 붙이세요.")
            }
            Section("주소창의 제안") {
                Toggle("북마크", isOn: preferences.binding(\.suggestsBookmarks))
                Toggle("방문 기록", isOn: preferences.binding(\.suggestsHistory))
                Note("제안은 이 맥에 있는 것에서만 찾습니다. 쓰는 동안 검색 엔진에 보내지 않습니다.")
            }
        }.formStyle(.grouped)
    }
}

private struct DownloadSettings: View {
    let store: TabStore
    @State private var picks = false
    @State private var problem: String?
    private var chosen: String? { store.preferences.values.downloadFolder }

    var body: some View {
        let folder = store.downloads.folder
        Form {
            Section("저장할 곳") {
                LabeledContent {
                    Button("바꾸기…") { picks = true }
                } label: {
                    Label((folder.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath, systemImage: "folder").lineLimit(1).truncationMode(.middle)
                }
                HStack {
                    Button("Finder에서 열기") { NSWorkspace.shared.open(folder) }
                    if chosen != nil { Button("“다운로드” 폴더로 되돌리기") { store.preferences.set(\.downloadFolder, nil) } }
                }
                if let chosen, URL(filePath: chosen, directoryHint: .isDirectory) != folder {
                    Note("고른 폴더(\(chosen))를 쓸 수 없어 지금은 “다운로드” 폴더에 받습니다.")
                }
                if let problem { Text(problem).foregroundStyle(.red) }
                Note("AI가 받는 파일도 여기에 저장합니다. AI의 다운로드는 먼저 묻습니다.")
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $picks, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            let path = url.path(percentEncoded: false)
            guard FileManager.default.isWritableFile(atPath: path) else {
                problem = "이 폴더에는 저장할 수 없습니다. 다른 폴더를 골라 주세요."
                return Announcer.say(problem!)
            }
            problem = nil
            store.preferences.set(\.downloadFolder, path)
        }
    }
}

private struct ReadingSettings: View {
    let browser: BrowserWindow
    private var store: TabStore { browser.store }

    var body: some View {
        Form {
            Section("소리로 읽기 (⇧⌘R)") {
                Picker("빠르기", selection: .init(get: { store.readAloud.speed }, set: store.readAloud.setSpeed)) {
                    ForEach(SpeechSpeed.allCases, id: \.self) { Text("\($0.rawValue, format: .number)배").tag($0) }
                }
            }
            Section("본문 크게 보기") {
                Picker("글자 크기", selection: .init(get: { store.reader.style.size }, set: { store.reader.change(.init(size: $0, theme: store.reader.style.theme), in: store.allTabs) })) {
                    ForEach(Reader.sizes, id: \.self) { Text("\(Int($0))").tag($0) }
                }
                Picker("색", selection: .init(get: { store.reader.style.theme }, set: browser.setReaderTheme)) { ForEach(Reader.Theme.allCases) { Text($0.label).tag($0) } }
            }
            Section("소리 자막") {
                Picker("영상의 말", selection: .init(get: { store.captions.settings.language }, set: store.captions.choose)) {
                    ForEach(LiveCaptions.Language.allCases) { Text($0.label).tag($0) }
                }
                Picker("자막 크기", selection: .init(get: { store.captions.settings.size }, set: store.captions.setSize)) {
                    ForEach(LiveCaptions.sizes, id: \.self) { Text("\(Int($0))").tag($0) }
                }
            }
        }.formStyle(.grouped)
    }
}

private struct PermissionSettings: View {
    let browser: BrowserWindow

    var body: some View {
        Form {
            Section("사이트와 앱") { PermissionRows(permissions: browser.agents.gate.permissions, agents: browser.agents, isInSheet: true) }
            Section("지난 작업") {
                LabeledContent("AI가 한 일을 30일 동안 이 맥에 보관합니다.") {
                    Button("작업 기록 보기…") { browser.leaveSettings { browser.openActivityHistory() } }
                }
            }
        }.formStyle(.grouped)
    }
}

private struct PrivacySettings: View {
    let browser: BrowserWindow
    @State private var clears: Clearing?
    @State private var result: String?
    private var store: TabStore { browser.store }

    private enum Clearing: Identifiable {
        case history, sites(Profile), translator
        var id: String {
            switch self {
            case .history: "history"
            case .sites(let profile): profile.rawValue
            case .translator: "translator"
            }
        }
        var title: String {
            switch self {
            case .history: "방문 기록을 모두 지울까요?"
            case .sites(.personal): "내 탭의 쿠키와 로그인을 모두 지울까요?"
            case .sites(.ai): "AI 탭의 쿠키와 로그인을 모두 지울까요?"
            case .translator: "번역 패널의 쿠키를 모두 지울까요?"
            }
        }
        var message: String {
            switch self {
            case .history: "되돌릴 수 없습니다. 사이트마다 기억한 확대 배율과 닫은 탭 목록도 지웁니다. 북마크와 로그인 상태는 그대로 둡니다."
            case .sites(.personal): "되돌릴 수 없습니다. 모든 사이트에서 로그아웃되고, 사이트가 이 맥에 저장한 것도 사라집니다. AI에게 넘긴 탭도 로그아웃되고, 확장 프로그램이 저장한 것도 지워질 수 있습니다. 방문 기록과 북마크는 그대로 둡니다."
            case .sites(.ai): "되돌릴 수 없습니다. AI 탭이 모든 사이트에서 로그아웃됩니다. 지금 작업 중인 AI가 있으면 그 작업이 멈출 수 있습니다."
            case .translator: "되돌릴 수 없습니다. 구글의 쿠키 동의와 안내를 다시 볼 수 있습니다."
            }
        }
    }

    var body: some View {
        Form {
            Section("방문 기록") {
                Toggle("방문 기록 남기기", isOn: store.preferences.binding(\.keepsHistory))
                Note("끄면 앞으로 보는 페이지를 기록에 넣지 않습니다. 이미 남은 기록은 그대로 있고, 열어 둔 탭은 다시 켤 때 되살리려고 저장합니다. AI가 연 탭은 원래 기록하지 않습니다.")
                HStack {
                    Button("기록 보기…") { browser.leaveSettings { browser.openHistory() } }
                    Button("기록 모두 지우기…", role: .destructive) { clears = .history }.disabled(!store.hasTraces)
                }
            }
            Section("쿠키와 로그인") {
                LabeledContent("내 탭") { Button("모두 지우기…", role: .destructive) { clears = .sites(.personal) } }
                LabeledContent("AI 탭") { Button("모두 지우기…", role: .destructive) { clears = .sites(.ai) } }
                LabeledContent("번역 패널") { Button("모두 지우기…", role: .destructive) { clears = .translator } }
                Note("셋은 서로 섞이지 않습니다.")
            }
            if let result { Label(result, systemImage: "checkmark.circle.fill").foregroundStyle(.secondary) }
        }
        .formStyle(.grouped)
        .confirmationDialog(clears?.title ?? "", isPresented: .init(get: { clears != nil }, set: { if !$0 { clears = nil } }), presenting: clears) { what in
            Button("모두 지우기", role: .destructive) { clear(what) }
            Button("취소", role: .cancel) {}
        } message: { Text($0.message) }
    }

    private func clear(_ what: Clearing) {
        Task {
            switch what {
            case .history: store.data.clearHistory()
            case .sites(let profile): await store.data.clearSites(profile)
            case .translator: await browser.translator.clearSites()
            }
            let done = switch what {
            case .history: "방문 기록을 지웠습니다."
            case .sites, .translator: "쿠키와 로그인을 지웠습니다. 열려 있는 페이지는 새로고침하세요."
            }
            result = done
            Announcer.say(done)
        }
    }
}

private struct SecuritySettings: View {
    let security: SecurityUpdates

    var body: some View {
        Form {
            Section("macOS와 Safari") {
                if security.lastChecked == nil {
                    Label("아직 확인하지 못했습니다", systemImage: "questionmark.circle")
                } else if security.pending.isEmpty {
                    Label("밀린 보안 업데이트를 찾지 못했습니다", systemImage: "checkmark.shield")
                } else {
                    ForEach(security.pending) { item in
                        LabeledContent("\(item.product.rawValue) \(item.latest)", value: "지금 \(item.installed) · 고친 취약점 \(item.fixes)개")
                    }
                    Button("소프트웨어 업데이트 열기") { security.openSoftwareUpdate() }
                }
                HStack {
                    Button("지금 확인") { Task { await security.checkNow() } }.disabled(security.isChecking)
                    if security.isChecking { ProgressView().controlSize(.small) }
                }
                if let date = security.lastChecked { LabeledContent("마지막 확인") { Text(date, format: .dateTime.month().day().hour().minute()) } }
                if let answer = security.answer { Note(answer) }
                Note("이 브라우저는 맥에 든 WebKit으로 웹페이지를 엽니다. 그래서 웹의 취약점은 macOS와 Safari를 업데이트해야 고쳐집니다. 이 앱의 새 버전을 알리는 것이 아닙니다.")
            }
        }.formStyle(.grouped)
    }
}

/// 메뉴에서 그대로 읽어, 단축키를 바꿔도 어긋나지 않는다.
private struct ShortcutList: View {
    var body: some View {
        Form {
            ForEach(MainMenu.shortcuts(in: NSApp.mainMenu), id: \.menu) { group in
                Section(group.menu) { ForEach(group.items, id: \.title) { item in LabeledContent(item.title) { Text(item.keys).monospaced() } } }
            }
        }.formStyle(.grouped)
    }
}

private struct AboutPage: View {
    private func value(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "개발용" }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56).accessibilityHidden(true)
                    VStack(alignment: .leading) {
                        Text("wi browser").font(.title3.bold())
                        Text("버전 \(value("CFBundleShortVersionString")) (\(value("CFBundleVersion")))").foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                LabeledContent("macOS", value: ProcessInfo.processInfo.operatingSystemVersionString)
                LabeledContent("라이선스", value: "MIT")
            }
        }.formStyle(.grouped)
    }
}
