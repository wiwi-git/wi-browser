import Observation
import SwiftUI
import WebKit

/// 보고 있는 페이지에서 글을 찾는다.
@MainActor @Observable
final class PageFind {
    private(set) var isShown = false
    var text = ""
    var isMissed = false
    /// 값이 바뀌면 찾기 칸에 커서를 둔다.
    private(set) var focus = 0
    /// 지금 보고 있는 페이지.
    @ObservationIgnored private let page: () -> WKWebView?

    init(page: @escaping () -> WKWebView?) { self.page = page }

    func open() {
        isShown = true
        focus += 1
    }
    func close() {
        isShown = false
        isMissed = false
        if let page = page() { page.window?.makeFirstResponder(page) }
    }
    func next() { Task { await find() } }
    func previous() { Task { await find(backwards: true) } }

    func find(backwards: Bool = false) async {
        guard let page = page(), !text.isEmpty else { return }
        let configuration = WKFindConfiguration()
        configuration.backwards = backwards
        configuration.wraps = true
        isMissed = (try? await page.find(text, configuration: configuration))?.matchFound != true
        // 다시 찾아도 없으면 그때마다 알린다.
        if isMissed { Announcer.say("찾는 글이 없습니다") }
    }
}

struct FindBar: View {
    @Bindable var find: PageFind
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            TextField("페이지에서 찾기", text: $find.text)
                .accessibilityLabel("페이지에서 찾기")
                .textFieldStyle(.roundedBorder).frame(width: 260)
                .focused($focused)
                .onSubmit { find.next() }
                .onExitCommand { find.close() }
            Button("이전", systemImage: "chevron.up") { find.previous() }.hint("이전 찾기 (⇧⌘G)")
            Button("다음", systemImage: "chevron.down") { find.next() }.hint("다음 찾기 (⌘G)")
            if find.isMissed { Text("찾는 글이 없습니다").foregroundStyle(.secondary) }
            Spacer()
            Button("닫기", systemImage: "xmark") { find.close() }.hint("찾기 닫기 (esc)")
        }
        .labelStyle(.iconOnly).buttonStyle(.borderless)
        .padding(.horizontal, 12).padding(.bottom, 8)
        .onChange(of: find.focus, initial: true) { focused = true }
        .onChange(of: find.text) { find.isMissed = false }
    }
}
