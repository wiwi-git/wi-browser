import SwiftUI

struct ConnectionsView: View {
    let connections: Connections
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("AI 앱 연결").font(.title2.bold())
            Text("버튼을 누르면 그 앱의 설정에 이 브라우저를 등록합니다. 바꾸기 전에 설정 파일을 같은 폴더에 백업하고, 다른 설정은 건드리지 않습니다.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(Connections.Client.allCases) { row($0) }
            HStack {
                Spacer()
                Button("닫기", action: close).keyboardShortcut(.cancelAction)
            }
        }
        .padding(24).frame(width: 520)
        .onAppear { connections.refresh() }
        // 다른 앱을 다녀오는 동안 설정이 바뀌었을 수 있다.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in connections.refresh() }
    }

    private func row(_ client: Connections.Client) -> some View {
        let status = connections.status[client] ?? .missing
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: status == .on ? "checkmark.circle.fill" : "circle").foregroundStyle(status == .on ? .green : .secondary)
                Text(client.rawValue).bold()
                Text(label(status)).foregroundStyle(.secondary)
                Spacer()
                switch status {
                case .missing: EmptyView()
                case .off: Button("연결") { connections.connect(client) }
                case .on: Button("연결 해제") { connections.disconnect(client) }
                case .moved:
                    Button("연결 해제") { connections.disconnect(client) }
                    Button("이 앱으로 바꾸기") { connections.connect(client) }
                }
            }
            if status != .missing { Text("~/" + client.file).font(.caption).foregroundStyle(.tertiary) }
            if case .moved(let path) = status { Text("등록된 위치: \(path)").font(.caption).foregroundStyle(.orange) }
            if let message = connections.messages[client] {
                Text(message).font(.caption).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12).background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 10))
    }

    private func label(_ status: Connections.Status) -> String {
        switch status {
        case .missing: "설치되지 않음"
        case .off: "연결 안 됨"
        case .on: "연결됨"
        case .moved: "다른 위치에 연결됨"
        }
    }
}
