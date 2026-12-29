import SwiftUI

/// 답을 기다리는 일. 웹페이지 위에 겹쳐 그려 페이지의 크기가 바뀌지 않게 한다.
struct RequestBars: View {
    let agents: Agents
    var body: some View {
        VStack(spacing: 0) {
            ForEach(agents.approvals.pending) { ApprovalBar(approvals: agents.approvals, request: $0) }
            ForEach(agents.sessions.filter { $0.handover != nil }) { HandoverBar(session: $0, agents: agents) }
        }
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
    let agents: Agents
    var body: some View {
        Bar(
            icon: "person.fill.questionmark", color: session.color, title: "\(session.label)이(가) 도움을 청합니다",
            detail: "AI가 쓴 글: \(session.handover?.reason ?? "")"
        ) {
            if let tab = session.currentTab, agents.store.selected !== tab { Button("탭 보기") { agents.store.select(tab) } }
            Button("안 하기") { session.handover?.done = false }
            Button("마쳤어요") { session.handover?.done = true }
        }
    }
}

private struct Bar<Buttons: View>: View {
    let icon: String
    let color: Color
    let title: String
    let detail: String
    @ViewBuilder let buttons: Buttons
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).foregroundStyle(color).padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).bold()
                Text(detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled).lineLimit(8)
            }
            Spacer()
            buttons
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(color.opacity(0.18))
        .background(.background)
        .overlay(alignment: .bottom) { Divider() }
        .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
    }
}
