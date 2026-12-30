import SwiftUI

/// 페이지 아래에 떠 있는 막대의 모양.
struct FloatingBar: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 18).padding(.vertical, 9).frame(minHeight: 44)
            .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 22))
            .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.separator) }
            .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
            .padding(.horizontal, 6).padding(.bottom, 18)
    }
}

/// 자리가 좁으면 두 줄로 나눠 끝의 버튼이 가리지 않게 한다.
struct BarRows<Buttons: View, Choices: View>: View {
    @ViewBuilder let buttons: Buttons
    @ViewBuilder let choices: Choices
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { choices; buttons }.modifier(FloatingBar())
            VStack(spacing: 8) { HStack(spacing: 14) { choices }; HStack(spacing: 14) { buttons } }.modifier(FloatingBar())
        }
    }
}

/// 하지 못한 이유를 보인다. 소리로만 알리면 듣지 못하는 사람은 아무 일도 없는 줄 안다.
struct NoticeBar: View {
    let notice: Notice
    let dismiss: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Text(notice.text).fixedSize(horizontal: false, vertical: true)
            IconButton("xmark", "닫기", dismiss)
        }
        .modifier(FloatingBar())
        .task(id: notice.id) {
            Announcer.say(notice.text)
            try? await Task.sleep(for: notice.duration)
            if !Task.isCancelled { dismiss() }
        }
    }
}
