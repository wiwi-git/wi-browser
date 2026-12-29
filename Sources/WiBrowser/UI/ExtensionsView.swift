import SwiftUI
import UniformTypeIdentifiers

/// 툴바의 확장 버튼. 누르면 켜진 확장이 나온다.
struct ExtensionsMenu: View {
    let browser: BrowserWindow
    private var extensions: Extensions { browser.store.extensions }

    var body: some View {
        Menu {
            ForEach(extensions.items.filter(\.isEnabled)) { item in
                let canRun = extensions.canRun(item.id, in: browser.store.selected)
                Button(canRun ? item.name : "\(item.name) (\(item.loadError == nil ? "이 탭에서는 쓸 수 없음" : "켜지 못함"))") { browser.runExtension(item.id) }.disabled(!canRun)
            }
            Divider()
            Button("확장 프로그램 관리…") { browser.openExtensions() }
        } label: {
            Image(systemName: "puzzlepiece.extension").frame(width: 20, height: 20)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("확장 프로그램").accessibilityLabel("확장 프로그램")
        .background(PopupAnchor(browser: browser))
    }
}

/// 확장의 창을 붙일 자리.
private struct PopupAnchor: NSViewRepresentable {
    let browser: BrowserWindow
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        browser.store.extensions.showPopup = { [weak view] popover in
            guard let view, view.window != nil else { return }
            popover.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
        }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}

/// 확장을 추가하고, 켜고 끄고, 지운다.
struct ExtensionsView: View {
    let browser: BrowserWindow
    @State private var picks = false
    @State private var isBusy = false
    @State private var candidate: Extensions.Candidate?
    @State private var removing: Extensions.Item?
    @State private var problem: String?
    private var extensions: Extensions { browser.store.extensions }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("확장 프로그램").font(.title2.bold())
            Text("추가한 확장은 내 탭에서만 돌고 AI 탭에는 들어가지 않습니다. 켜거나 끈 뒤에는 열린 페이지를 새로고침하세요. 광고 차단은 적용되기까지 몇 초 걸립니다.").foregroundStyle(.secondary)
            ScrollView { VStack(spacing: 0) { ForEach(extensions.items) { row($0) } } }
            if let problem { Text(problem).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                Button("확장 추가…") { picks = true }.disabled(isBusy)
                if isBusy { ProgressView().controlSize(.small) }
                Spacer()
                Button("닫기") { browser.showsExtensions = false }.keyboardShortcut(.cancelAction).disabled(isBusy)
            }
        }
        .padding(20).frame(width: 560, height: 440)
        .fileImporter(isPresented: $picks, allowedContentTypes: [.folder, .zip]) { result in
            switch result {
            case .success(let url): prepare(url)
            case .failure(let error): problem = "파일을 고르지 못했습니다. \(error.localizedDescription)"
            }
        }
        .sheet(item: $candidate) { confirm($0) }
        .confirmationDialog(
            "\(removing?.name ?? "확장")을(를) 지울까요?", isPresented: .init(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { item in
            Button("지우기", role: .destructive) { work("지우지 못했습니다.") { try await extensions.remove(item.id) } }
            Button("취소", role: .cancel) {}
        } message: { _ in
            Text("이 확장이 저장한 설정도 함께 지워집니다.")
        }
    }

    private func row(_ item: Extensions.Item) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if let icon = item.icon { Image(nsImage: icon).resizable() } else { Image(systemName: item.isBuiltIn ? "shield.lefthalf.filled" : "puzzlepiece.extension").resizable().scaledToFit() }
            }.frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name) + Text(item.version.isEmpty ? "" : "  \(item.version)").foregroundStyle(.secondary)
                if let error = item.loadError {
                    Text("켜지 못했습니다: \(error)").font(.caption).foregroundStyle(.red)
                } else {
                    Text(item.summary + (item.isBuiltIn ? " AI 탭에서도 돕니다." : "")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                if item.isBuiltIn { filters }
            }
            Spacer()
            if item.hasOptions, item.isEnabled { Button("설정") { browser.openExtensionOptions(item.id) }.accessibilityLabel("\(item.name) 설정") }
            if !item.isBuiltIn {
                Button("\(item.name) 지우기", systemImage: "trash") { removing = item }.labelStyle(.iconOnly).buttonStyle(.borderless).help("지우기").disabled(isBusy)
            }
            Toggle("\(item.name) 켜기", isOn: .init(get: { item.isEnabled }, set: { on in work("설정을 바꾸지 못했습니다.") { try await extensions.setEnabled(item.id, on) } }))
                .toggleStyle(.switch).labelsHidden().disabled(isBusy)
        }
        .padding(.vertical, 10)
    }

    /// 목록의 라이선스에 따라 출처와, 바꿔 쓴다는 것을 밝힌다.
    private var filters: some View {
        let updater = extensions.adBlock
        return VStack(alignment: .leading, spacing: 2) {
            DisclosureGroup("광고 목록 \(updater.lists.count)개 중 \(updater.lists.count(where: \.isEnabled))개 사용") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(updater.lists) { list in
                        VStack(alignment: .leading, spacing: 1) {
                            Toggle(isOn: .init(get: { list.isEnabled }, set: { on in Task { await updater.setList(list, on) } })) {
                                Text(list.source.name).foregroundStyle(.primary)
                            }.toggleStyle(.checkbox)
                            // 링크를 체크박스의 이름과 따로 고를 수 있게 밖에 둔다.
                            Group {
                                Text(list.date.map { "\($0.formatted(date: .abbreviated, time: .shortened))에 받음" } ?? "아직 받지 않음")
                                Text(.init("출처: [\(list.source.author)](\(list.source.home)) · [\(list.source.license)](\(list.source.licensePage))"))
                                if let problem = list.problem { Text(problem).foregroundStyle(.red) }
                            }.padding(.leading, 20)
                        }
                    }
                }.padding(.top, 6)
            }
            if updater.lists.contains(where: { $0.isEnabled && $0.problem != nil }) { Text("받지 못한 목록이 있습니다.").foregroundStyle(.red) }
            if let problem = updater.problem { Text(problem).foregroundStyle(.red) }
            HStack(spacing: 6) {
                Text("앱에 맞는 규칙으로 바꿔 씁니다.")
                Button(updater.isUpdating ? "적용하는 중…" : "지금 받기") { Task { await updater.refresh(force: true) } }.buttonStyle(.link).disabled(updater.isUpdating)
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        .environment(\.openURL, OpenURLAction { url in
            browser.showsExtensions = false
            browser.store.open(url, select: true)
            return .handled
        })
    }

    private func confirm(_ item: Extensions.Candidate) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("“\(item.name)”을(를) 추가할까요?").font(.title3.bold())
            Text(["버전 \(item.version)", item.summary].filter { $0 != "버전 " && !$0.isEmpty }.joined(separator: "\n")).foregroundStyle(.secondary)
            if item.access.isEmpty {
                Text("특별한 권한을 요구하지 않습니다.")
            } else {
                Text("이 확장이 할 수 있는 일:")
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(item.access, id: \.self) { Label($0, systemImage: "exclamationmark.circle").fixedSize(horizontal: false, vertical: true) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 150)
            }
            Text("만든 사람을 믿을 수 있을 때만 추가하세요. 앱은 확장의 안전을 검사하지 않습니다.").font(.callout)
            HStack {
                Spacer()
                Button("취소") {
                    extensions.discard(item)
                    candidate = nil
                }.keyboardShortcut(.cancelAction)
                Button("추가") {
                    candidate = nil
                    work("추가하지 못했습니다.") { try await extensions.add(item) }
                }
            }
        }
        .padding(20).frame(width: 440).interactiveDismissDisabled()
    }

    private func prepare(_ url: URL) { work("추가하지 못했습니다.") { candidate = try await extensions.prepare(url) } }

    private func work(_ failure: String, _ body: @escaping () async throws -> Void) {
        problem = nil
        isBusy = true
        Task {
            do { try await body() } catch { problem = "\(failure) \(error.localizedDescription)" }
            isBusy = false
        }
    }
}
