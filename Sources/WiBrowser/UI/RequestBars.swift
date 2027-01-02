import SwiftUI

private extension EnvironmentValues {
    @Entry var announces: @MainActor () -> Bool = { true }
}

/// 답을 기다리는 일. 웹페이지 위에 겹쳐 그려 페이지의 크기가 바뀌지 않게 한다.
struct RequestBars: View {
    let browser: BrowserWindow
    private var agents: Agents { browser.agents }
    var body: some View {
        VStack(spacing: 0) {
            ForEach(agents.approvals.pending) { ApprovalBar(approvals: agents.approvals, request: $0) }
            ForEach(agents.sessions.filter { $0.handover != nil }) { HandoverBar(session: $0, browser: browser) }
            SecurityBar(browser: browser)
        }
        // 막대는 모든 창에 보이지만 쓰는 창에서 한 번만 읽는다.
        .environment(\.announces) { [weak browser] in browser.map { $0.front === $0 } ?? false }
    }
}

private struct ApprovalBar: View {
    let approvals: Approvals
    let request: Approvals.Request
    /// 갑자기 나타난 버튼을 잘못 누르지 않게 잠깐 막는다.
    @State private var ready = false

    var body: some View {
        Bar(icon: "hand.raised.fill", color: request.session?.color ?? .purple, title: request.title, detail: request.detail) {
            Button("거절") { approvals.answer(request.id, .deny) }
            if request.canRemember {
                Button("이번 연결만") { approvals.answer(request.id, .allow) }
                Button("항상 허용") { approvals.answer(request.id, .always) }
            } else {
                Button("허용") { approvals.answer(request.id, .allow) }
            }
        }
        .disabled(!ready)
        .task {
            try? await Task.sleep(for: .milliseconds(500))
            ready = true
        }
    }
}

private struct HandoverBar: View {
    let session: Session
    let browser: BrowserWindow
    var body: some View {
        Bar(
            icon: "person.fill.questionmark", color: session.color, title: "\(session.label)이(가) 도움을 청합니다",
            detail: "AI가 쓴 글: \(session.handover?.reason ?? "")"
        ) {
            if let tab = session.currentTab, browser.store.selected !== tab { Button("탭 보기") { browser.store.show(tab) } }
            Button("안 하기") { session.handover?.done = false }
            Button("마쳤어요") { session.handover?.done = true }
        }
    }
}

/// 밀린 macOS와 Safari의 보안 업데이트. 이 앱의 새 버전으로 읽히지 않게, 무엇의 업데이트이고 어디서 설치하는지 늘 밝힌다. AI가 답을 기다리는 것보다 아래에 둔다.
private struct SecurityBar: View {
    let browser: BrowserWindow
    private var security: SecurityUpdates { browser.security }

    var body: some View {
        if !security.shown.isEmpty {
            Bar(
                icon: "exclamationmark.shield.fill", color: security.isExploited ? .red : .orange,
                title: "\(names) 보안 업데이트가 있습니다" + (security.isExploited ? ": 실제 공격에 쓰인 취약점" : ""), detail: detail
            ) {
                ForEach(security.shown) { item in
                    if let page = item.page { Button("\(item.product.rawValue) 설명") { browser.store.open(page, select: true) } }
                }
                Button("나중에") { security.later() }
                Button("시스템 설정 열기") { security.openSoftwareUpdate() }
            }
        } else if security.isChecking {
            // 스스로 확인할 때는 알리지 않는다.
            EmptyView()
        } else if let answer = security.answer {
            Bar(icon: "checkmark.shield", color: .secondary, title: "macOS와 Safari 보안 업데이트", detail: answer) { Button("닫기") { security.dismissAnswer() } }
        }
    }

    private var names: String { security.shown.map(\.product.rawValue).joined(separator: "와 ") }

    private var detail: String {
        let lines = security.shown.map { "\($0.product.rawValue) \($0.installed) → \($0.latest): 보안 문제 \($0.fixes)건" + ($0.exploited.isEmpty ? "" : ", 실제 공격에 쓰인 것 \($0.exploited.count)건") }
        return (lines + ["Apple의 업데이트이며 시스템 설정에서 설치합니다. wi browser 앱의 업데이트가 아닙니다."]).joined(separator: "\n")
    }
}

private struct Bar<Buttons: View>: View {
    let icon: String
    let color: Color
    let title: String
    let detail: String
    @ViewBuilder let buttons: Buttons
    @Environment(\.announces) private var announces
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(color).padding(.top, 2).accessibilityHidden(true)
            // 좁은 창에서는 버튼을 글 아래로 내린다. 버튼의 글자가 잘리면 무엇을 누르는지 알 수 없다.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    text.frame(minWidth: 240, idealWidth: 240, maxWidth: .infinity, alignment: .leading)
                    buttons.fixedSize()
                }
                VStack(alignment: .leading, spacing: 8) {
                    text.frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 8) { buttons.lineLimit(1) }
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(color.opacity(0.18))
        .background(.background)
        .overlay(alignment: .bottom) { Divider() }
        .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
        .accessibilityElement(children: .contain).accessibilityLabel(title)
        .onChange(of: title, initial: true) { if announces() { Announcer.say("\(title). \(detail)") } }
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).bold()
            Text(detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(8)
        }
    }
}
