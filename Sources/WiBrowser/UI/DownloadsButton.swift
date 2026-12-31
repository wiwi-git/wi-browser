import SwiftUI

/// 받은 파일이 있을 때만 도구 막대에 보인다. 누르면 목록이 뜬다.
/// 목록을 저절로 띄우지 않는다. AI가 받는 동안 사용자가 하던 일을 가로막는다.
struct DownloadsButton: View {
    let downloads: Downloads
    @State private var showsList = false

    private var isRunning: Bool { downloads.items.contains { $0.state == .running } }
    /// 목록을 비울 때까지 남긴다. 뒤에 받은 것이 성공해도 실패를 놓치지 않게 한다.
    private var hasFailed: Bool { downloads.items.contains { if case .failed = $0.state { true } else { false } } }
    private var label: String { hasFailed ? "다운로드, 실패한 것이 있음" : isRunning ? "다운로드, 받는 중" : "다운로드" }

    var body: some View {
        IconButton(hasFailed ? "exclamationmark.circle" : isRunning ? "arrow.down.circle.dotted" : "arrow.down.circle", label) { showsList.toggle() }
            .popover(isPresented: $showsList, arrowEdge: .bottom) { DownloadList(downloads: downloads).frame(width: 300) }
    }
}

private struct DownloadList: View {
    let downloads: Downloads

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("다운로드").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("목록 비우기") { downloads.clearFinished() }.controlSize(.small).help("받은 파일은 남습니다")
            }
            ForEach(downloads.items.prefix(8)) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                    switch item.state {
                    case .running: ProgressView(value: item.progress).controlSize(.small)
                    case .done:
                        Button("Finder에서 보기") { NSWorkspace.shared.activateFileViewerSelecting([item.file]) }
                            .buttonStyle(.link).font(.caption)
                    case .failed(let reason): Text("실패: \(reason)").font(.caption).foregroundStyle(.red).lineLimit(2)
                    }
                }
            }
        }.padding(14)
    }
}
