import SwiftUI

/// 소리로 읽는 동안 페이지 아래에 뜨는 조작 막대.
struct ReadAloudBar: View {
    let browser: BrowserWindow
    private var readAloud: ReadAloud { browser.store.readAloud }

    var body: some View {
        if readAloud.state == .preparing {
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text("읽을 글을 찾는 중…")
                IconButton("xmark", "읽기 끝내기") { readAloud.stop() }
            }
            .modifier(FloatingBar())
        } else if readAloud.state != .idle {
            BarRows {
                IconButton("backward.fill", "앞 문장", isEnabled: readAloud.index > 0) { readAloud.move(-1) }
                // 버튼을 바꿔 끼우면 키보드와 VoiceOver가 있던 자리를 잃는다.
                IconButton(
                    readAloud.state == .reading ? "pause.fill" : "play.fill", readAloud.state == .reading ? "잠시 멈춤 (⇧⌘R)" : "이어 읽기 (⇧⌘R)"
                ) { readAloud.toggle() }
                IconButton("forward.fill", "다음 문장", isEnabled: readAloud.index + 1 < readAloud.sentences.count) { readAloud.move(1) }
                IconButton("xmark", "읽기 끝내기") { readAloud.stop() }
            } choices: {
                if !readAloud.isOn(browser.store.selected) {
                    Text("탭: \(readAloud.title.count > 14 ? readAloud.title.prefix(13) + "…" : readAloud.title[...])").lineLimit(1)
                        .accessibilityLabel("다른 탭을 읽는 중: \(readAloud.title)")
                }
                Text("\(readAloud.index + 1) / \(readAloud.sentences.count)").monospacedDigit().foregroundStyle(.secondary).fixedSize()
                    .accessibilityLabel("\(readAloud.sentences.count)문장 가운데 \(readAloud.index + 1)번째")
                Picker("빠르기", selection: Binding(get: { readAloud.speed }, set: readAloud.setSpeed)) {
                    ForEach(SpeechSpeed.allCases, id: \.self) { Text("\($0.rawValue, format: .number)배").tag($0) }
                }.labelsHidden().fixedSize().accessibilityLabel("읽는 빠르기")
            }
        } else if let problem = readAloud.problem {
            NoticeBar(notice: problem, dismiss: readAloud.dismissProblem)
        }
    }
}
