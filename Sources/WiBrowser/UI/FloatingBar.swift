import SwiftUI

/// 페이지 아래에 떠 있는 막대의 모양.
struct FloatingBar: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 18).frame(height: 44)
            .background(Color(nsColor: .windowBackgroundColor), in: .capsule)
            .overlay { Capsule().strokeBorder(.separator) }
            .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
            .padding(.bottom, 18)
    }
}

/// 하지 못한 이유를 잠깐 보인다.
struct ProblemBar: View {
    let text: String
    let dismiss: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Text(text)
            IconButton("xmark", "닫기", dismiss)
        }
        .modifier(FloatingBar())
        .task(id: text) {
            Announcer.say(text)
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { dismiss() }
        }
    }
}
