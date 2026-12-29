import SwiftUI

/// AI별 동작 기록과 일시정지, 사이트 권한.
struct ActivityPanel: View {
    let browser: BrowserWindow
    private var agents: Agents { browser.agents }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("AI 활동").font(.headline)
                Spacer()
                Button("닫기", systemImage: "xmark") { browser.toggleActivity() }.labelStyle(.iconOnly).buttonStyle(.borderless)
            }.padding(.horizontal, 14).frame(height: 44)
            Divider()
            if agents.sessions.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("연결된 AI가 없습니다.").foregroundStyle(.secondary)
                    Button("AI 앱 연결…") { browser.openConnections() }
                }.padding(14)
                Spacer()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        ForEach(agents.sessions) { SessionLog(session: $0, agents: agents) }
                    }.padding(14)
                }
            }
            Divider()
            PermissionList(permissions: agents.gate.permissions, agents: agents)
        }
        .background(.regularMaterial)
    }
}

private struct SessionLog: View {
    let session: Session
    let agents: Agents

    private var status: String {
        if !session.connected { return "연결 끝남" }
        if session.handover != nil { return "사용자를 기다림" }
        if let reason = session.pauseReason { return "멈춤 · \(reason)" }
        if agents.approvals.pending.contains(where: { $0.session === session }) { return "승인을 기다림" }
        return session.entries.last?.state == .running ? "작업 중" : "대기"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(session.connected ? session.color : .secondary).frame(width: 8, height: 8)
                Text(session.label).bold()
                Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if session.connected {
                HStack {
                    if session.isPaused {
                        Button("다시 시작", systemImage: "play.fill") { session.resume() }.buttonStyle(.borderedProminent).tint(session.color)
                    } else {
                        Button("일시정지", systemImage: "pause.fill") { agents.pause(session, "일시정지") }
                        Button("직접 조작", systemImage: "hand.point.up.left") {
                            agents.pause(session, "직접 조작")
                            if let tab = session.currentTab { agents.store.select(tab) }
                        }.disabled(session.currentTab == nil)
                    }
                }.controlSize(.small)
            }
            VStack(alignment: .leading, spacing: 5) {
                ForEach(session.entries.suffix(30).reversed()) { EntryRow(entry: $0) }
            }
        }
    }
}

private struct EntryRow: View {
    let entry: Session.Entry
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Group {
                switch entry.state {
                case .running: Image(systemName: "ellipsis").foregroundStyle(.secondary)
                case .done: Image(systemName: "checkmark").foregroundStyle(.green)
                case .failed: Image(systemName: "xmark").foregroundStyle(.red)
                }
            }.font(.caption2).frame(width: 12)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.title + (entry.detail.isEmpty ? "" : " \(entry.detail)")).lineLimit(2)
                if case .failed(let code) = entry.state { Text(Self.reasons[code] ?? code).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 4)
            Text(entry.start, format: .dateTime.hour().minute()).foregroundStyle(.tertiary)
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }
    private static let reasons = [
        "denied": "허용하지 않음", "no_answer": "답이 없어 실행하지 않음", "paused": "멈춤", "resumed": "다시 시작함",
        "stale_ref": "페이지가 바뀜", "covered": "다른 요소가 가림", "timeout": "시간 초과", "load_failed": "열지 못함",
    ]
}

private struct PermissionList: View {
    let permissions: SitePermissions
    let agents: Agents
    @State private var host = ""
    @State private var open = false

    var body: some View {
        DisclosureGroup("사이트 권한", isExpanded: $open) {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(permissions.sites, id: \.host) { site in
                        HStack {
                            Text(site.host).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Picker(site.host, selection: Binding(get: { site.level }, set: { agents.setPermission(site.host, $0) })) {
                                ForEach(SitePermissions.Level.allCases, id: \.self) { Text($0.label).tag($0) }
                            }.labelsHidden().fixedSize()
                            Button("지우기", systemImage: "xmark") { agents.setPermission(site.host, nil) }
                                .labelStyle(.iconOnly).buttonStyle(.borderless)
                        }
                    }
                    HStack {
                        TextField("차단할 도메인", text: $host).textFieldStyle(.roundedBorder).onSubmit(block)
                        Button("차단", action: block).disabled(typed == nil)
                    }
                    ForEach(permissions.clients, id: \.self) { name in
                        HStack {
                            Text("연결 허용: \(name)").lineLimit(1)
                            Spacer()
                            Button("지우기", systemImage: "xmark") { permissions.setClient(name, allowed: false) }
                                .labelStyle(.iconOnly).buttonStyle(.borderless)
                        }
                    }
                    Text("정하지 않은 사이트는 읽기만 합니다.").foregroundStyle(.secondary)
                }.padding(.top, 6)
            }.frame(maxHeight: 220)
        }
        .font(.caption).controlSize(.small).padding(14)
    }

    /// 주소를 통째로 붙여 넣어도 도메인만 쓴다.
    private var typed: String? {
        let text = host.trimmingCharacters(in: .whitespaces)
        let found = URL(string: text.contains("://") ? text : "https://" + text)?.host()
        return found?.isEmpty == false ? found : nil
    }
    private func block() {
        guard let typed else { return }
        agents.setPermission(typed, .block)
        host = ""
    }
}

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

extension Session {
    var color: Color { Color(nsColor: nsColor) }
}
