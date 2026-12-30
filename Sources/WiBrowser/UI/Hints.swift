import Observation
import SwiftUI

/// 버튼 위에 포인터를 올리면 뜨는 힌트. macOS의 힌트는 늦게 뜨고 앱이 앞에 있을 때만 나와 직접 그린다.
/// 창 하나에 하나만 뜬다.
@MainActor @Observable
final class Hints {
    struct Hint: Equatable {
        let owner: UUID
        let text: String
        /// 버튼이 창에서 차지하는 자리.
        let anchor: CGRect
    }
    private(set) var shown: Hint?
    @ObservationIgnored private var waiting: Task<Void, Never>?

    func enter(_ hint: Hint) {
        waiting?.cancel()
        // 이미 떠 있으면 옆 버튼으로 옮겨 갈 때 기다리지 않는다.
        if shown != nil { return shown = hint }
        waiting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.4))
            if !Task.isCancelled { self?.shown = hint }
        }
    }

    /// 옆 버튼에 먼저 들어간 뒤에 나왔다는 알림이 올 수 있어, 그 버튼의 힌트일 때만 지운다.
    func leave(_ owner: UUID) {
        if let shown, shown.owner != owner { return }
        hide()
    }

    func hide() {
        waiting?.cancel()
        shown = nil
    }
}

extension View {
    /// 창 안의 버튼에 힌트를 단다. 따로 뜨는 창(sheet)에서는 `help`를 쓴다.
    /// VoiceOver는 버튼의 이름을 읽으므로 같은 말을 두 번 읽지 않게 힌트는 알리지 않는다.
    func hint(_ text: String) -> some View { modifier(HintSource(text: text)) }
}

private struct HintSource: ViewModifier {
    let text: String
    @Environment(Hints.self) private var hints: Hints?
    @State private var id = UUID()
    @State private var frame = CGRect.zero
    /// 키보드로 버튼에 온 사람에게도 뜬다.
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            .focused($focused)
            .onHover(perform: show)
            .onChange(of: focused) { show(focused) }
            .onDisappear { hints?.leave(id) }
    }

    private func show(_ isHere: Bool) {
        if isHere { hints?.enter(.init(owner: id, text: text, anchor: frame)) } else { hints?.leave(id) }
    }
}

/// 버튼 아래, 자리가 없으면 위에 그린다. 창 밖으로 나가지 않는다.
struct HintLayer: View {
    let hints: Hints
    @State private var size = CGSize.zero

    var body: some View {
        GeometryReader { area in
            if let hint = hints.shown {
                let window = area.frame(in: .global), below = hint.anchor.maxY + 6
                let y = below + size.height > window.maxY - 6 ? hint.anchor.minY - 6 - size.height : below
                let x = min(max(hint.anchor.midX - size.width / 2, window.minX + 6), max(window.maxX - size.width - 6, window.minX + 6))
                // 짧으면 글만큼, 길면 300까지 넓히고 줄을 바꾼다. 실제로 그려질 크기를 재야 버튼을 덮지 않는다.
                ViewThatFits(in: .horizontal) {
                    Text(hint.text).fixedSize()
                    Text(hint.text).lineLimit(4).frame(width: 282, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                }
                    .font(.callout)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 7))
                    .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.separator) }
                    .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                    .frame(width: 300, height: 200, alignment: .topLeading)
                    .offset(x: x - window.minX, y: y - window.minY)
                    // 크기를 재기 전 한 번은 엉뚱한 자리에 그려진다.
                    .opacity(size == .zero ? 0 : 1)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}
