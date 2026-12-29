import SwiftUI

/// 소리로 읽는 동안 페이지 아래에 뜨는 조작 막대.
struct ReadAloudBar: View {
    let readAloud: ReadAloud

    var body: some View {
        if readAloud.state != .idle {
            HStack(spacing: 14) {
                IconButton("backward.fill", "앞 문장", isEnabled: readAloud.index > 0) { readAloud.move(-1) }
                if readAloud.state == .reading {
                    IconButton("pause.fill", "잠시 멈춤 (⇧⌘R)") { readAloud.toggle() }
                } else {
                    IconButton("play.fill", "이어 읽기 (⇧⌘R)") { readAloud.toggle() }
                }
                IconButton("forward.fill", "다음 문장", isEnabled: readAloud.index + 1 < readAloud.sentences.count) { readAloud.move(1) }
                Text("\(readAloud.index + 1) / \(readAloud.sentences.count)").monospacedDigit().foregroundStyle(.secondary)
                    .accessibilityLabel("\(readAloud.sentences.count)문장 가운데 \(readAloud.index + 1)번째")
                Picker("빠르기", selection: Binding(get: { readAloud.speed }, set: readAloud.setSpeed)) {
                    ForEach(SpeechSpeed.allCases, id: \.self) { Text("\($0.rawValue, format: .number)배").tag($0) }
                }.labelsHidden().fixedSize().accessibilityLabel("읽는 빠르기")
                IconButton("xmark", "읽기 끝내기") { readAloud.stop() }
            }
            .modifier(FloatingBar())
        } else if let problem = readAloud.problem {
            ProblemBar(text: problem, dismiss: readAloud.dismissProblem)
        }
    }
}
