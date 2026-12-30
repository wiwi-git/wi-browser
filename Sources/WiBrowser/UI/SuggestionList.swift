import Observation
import SwiftUI

/// 주소창에 쓰는 동안 보이는 제안과, 화살표로 고른 자리.
@MainActor @Observable
final class AddressSuggestions {
    private(set) var items: [Suggestion] = []
    var chosen: Int?
    var choice: Suggestion? { chosen.flatMap { items.indices.contains($0) ? items[$0] : nil } }

    func show(_ found: [Suggestion]) {
        let old = items.first { $0.isTarget }?.url
        items = found
        chosen = nil
        // 검색이 아니라 북마크로 간다는 것을 누르기 전에 안다.
        if let target = found.first(where: \.isTarget), target.url != old { Announcer.say("Enter를 누르면 북마크 \(target.title)(으)로 갑니다.") }
    }
    func hide() { show([]) }
    /// 화살표로 고르는 동안 커서는 입력칸에 있어 VoiceOver가 고른 것을 읽지 않는다.
    func announce() {
        if let choice { Announcer.say("\(choice.isBookmark ? "북마크" : "방문 기록"), \(choice.title.isEmpty ? choice.url.host() ?? "" : choice.title)") }
    }

    /// 끝에서 더 움직이면 직접 쓴 글로 돌아간다.
    func move(_ step: Int) -> Bool {
        guard !items.isEmpty else { return false }
        let next = (chosen ?? (step > 0 ? -1 : items.count)) + step
        chosen = items.indices.contains(next) ? next : nil
        return true
    }
}

/// 웹페이지 위에 겹쳐 그린다. 페이지의 크기는 바뀌지 않는다.
struct SuggestionList: View {
    let suggestions: AddressSuggestions
    let open: (String) -> Void

    var body: some View {
        if !suggestions.items.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(suggestions.items.enumerated()), id: \.element.id) { index, item in
                    SuggestionRow(item: item, isChosen: index == suggestions.chosen) { open(item.url.absoluteString) }
                }
            }
            .padding(6)
            .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator) }
            .shadow(radius: 12, y: 4)
        }
    }
}

private struct SuggestionRow: View {
    let item: Suggestion
    let isChosen: Bool
    let open: () -> Void
    /// 마우스는 강조만 한다. 목록이 우연히 포인터 밑에 떠도 Enter는 쓴 글을 연다.
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 8) {
                Image(systemName: item.isBookmark ? "star.fill" : "clock")
                    .foregroundStyle(item.isBookmark ? .yellow : .secondary).frame(width: 16)
                Text(item.title.isEmpty ? item.url.host() ?? "" : item.title).lineLimit(1).layoutPriority(1)
                Text(item.url.absoluteString).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if let keyword = item.keyword { Text(keyword).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                if item.isTarget { Text("Enter로 이동").font(.caption).foregroundStyle(.secondary).fixedSize() }
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background(isChosen ? Color.accentColor.opacity(0.4) : .primary.opacity(hovering ? 0.08 : 0), in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
