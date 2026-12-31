import SwiftUI

/// 받은 파일이 있을 때만 도구 막대에 보인다. 누르면 목록이 뜬다.
/// 목록을 저절로 띄우지 않는다. AI가 받는 동안 사용자가 하던 일을 가로막는다.
struct DownloadsButton: View {
    let downloads: Downloads
    @State private var showsList = false

    private var isRunning: Bool { downloads.items.contains { $0.state == .running } }
    /// 가장 최근 것이 실패했다.
    private var hasFailed: Bool { if case .failed = downloads.items.first?.state { true } else { false } }
    private var label: String { isRunning ? "다운로드, 받는 중" : hasFailed ? "다운로드, 실패함" : "다운로드" }

    var body: some View {
        IconButton(isRunning ? "arrow.down.circle.dotted" : hasFailed ? "exclamationmark.circle" : "arrow.down.circle", label) { showsList.toggle() }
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
