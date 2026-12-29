import SwiftUI

/// 소리로 읽는 동안 페이지 아래에 뜨는 조작 막대.
struct ReadAloudBar: View {
    let reader: ReadAloud

    var body: some View {
        if reader.state != .idle {
            HStack(spacing: 14) {
                button("backward.fill", "앞 문장") { reader.move(-1) }.disabled(reader.index == 0)
                button(reader.state == .reading ? "pause.fill" : "play.fill", reader.state == .reading ? "잠시 멈춤 (⇧⌘R)" : "이어 읽기 (⇧⌘R)") { reader.toggle() }
                button("forward.fill", "다음 문장") { reader.move(1) }.disabled(reader.index + 1 >= reader.sentences.count)
                Text("\(reader.index + 1) / \(reader.sentences.count)").monospacedDigit().foregroundStyle(.secondary)
                    .accessibilityLabel("\(reader.sentences.count)문장 가운데 \(reader.index + 1)번째")
                Picker("빠르기", selection: Binding(get: { reader.speed }, set: reader.setSpeed)) {
                    ForEach(ReadAloud.speeds, id: \.self) { Text("\($0, format: .number)배").tag($0) }
                }.labelsHidden().fixedSize().accessibilityLabel("읽는 빠르기")
                button("xmark", "읽기 끝내기") { reader.stop() }
            }
            .modifier(FloatingBar())
        } else if let problem = reader.problem {
            ProblemBar(text: problem, dismiss: reader.dismissProblem)
        }
    }

    private func button(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 20, height: 20) }
            .buttonStyle(.borderless).accessibilityLabel(label.withoutKeys).hint(label)
    }
}

/// 하지 못한 이유를 잠깐 보인다.
struct ProblemBar: View {
    let text: String
    let dismiss: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Text(text)
            Button(action: dismiss) { Image(systemName: "xmark").frame(width: 20, height: 20) }
                .buttonStyle(.borderless).accessibilityLabel("닫기").hint("닫기")
        }
        .modifier(FloatingBar())
        .task(id: text) {
            Announcer.say(text)
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { dismiss() }
        }
    }
}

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

extension String {
    /// 힌트에서 "(⌘R)" 같은 단축키를 뺀 이름. VoiceOver는 기호를 하나씩 읽는다.
    var withoutKeys: String { replacing(/\ \([^)]*\)$/, with: "") }
}
