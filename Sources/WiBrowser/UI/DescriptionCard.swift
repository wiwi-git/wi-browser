import SwiftUI

/// AI의 화면 설명을 페이지 아래에 보인다.
struct DescriptionCard: View {
    let browser: BrowserWindow
    @State private var question = ""
    private var describer: ScreenDescriber { browser.describer }

    var body: some View {
        Group {
            if describer.state != .hidden {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(describer.question.isEmpty ? "화면 설명" : describer.question).font(.headline).lineLimit(2).accessibilityAddTraits(.isHeader)
                        Spacer()
                        if describer.state == .done {
                            // 버튼을 바꿔 끼우면 키보드와 VoiceOver가 있던 자리를 잃는다.
                            IconButton(describer.isSpeaking ? "stop.fill" : "speaker.wave.2", describer.isSpeaking ? "그만 듣기" : "설명을 소리로 듣기") {
                                if describer.isSpeaking { describer.stopSpeaking() } else { browser.speakDescription() }
                            }
                            IconButton("arrow.clockwise", "화면을 다시 찍어 설명") { describer.retry() }
                        }
                        IconButton("xmark", "설명 닫기 (⇧⌘D)") { describer.close() }
                    }
                    content
                }
                .padding(16).frame(maxWidth: 620)
                .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.separator) }
                .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                .padding(.horizontal, 18).padding(.bottom, 18)
                .accessibilityElement(children: .contain).accessibilityLabel("화면 설명")
            }
        }
        .onChange(of: describer.state) { _, state in announce(state) }
        // 다른 탭의 설명이 남아 있으면 지금 화면의 것으로 잘못 안다.
        .onChange(of: browser.store.selected?.id) { describer.close() }
    }

    @ViewBuilder private var content: some View {
        switch describer.state {
        case .hidden: EmptyView()
        case .asking:
            Text(Self.notice).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("취소") { describer.close() }
                Button("보내고 설명 받기") { describer.agree() }.buttonStyle(.borderedProminent)
            }
        case .failed(let reason):
            Text(reason).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button("다시 시도") { describer.retry() } }
        case .working, .done:
            if describer.text.isEmpty {
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text("화면을 살펴보는 중…").foregroundStyle(.secondary) }
            } else {
                ViewThatFits(in: .vertical) { answer; ScrollView { answer } }.frame(maxHeight: 240)
            }
            if describer.state == .done {
                TextField("화면에 대해 더 묻기 (예: 로그인 버튼은 어디에 있어?)", text: $question)
                    .textFieldStyle(.roundedBorder).onSubmit(ask)
            }
            Text("누를 때마다 화면 그림이 Claude로 보내집니다. 설명은 틀릴 수 있습니다.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var answer: some View {
        Text(describer.text).textSelection(.enabled).lineSpacing(3).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func ask() {
        let asked = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !asked.isEmpty else { return }
        question = ""
        describer.ask(asked)
    }

    private func announce(_ state: ScreenDescriber.State) {
        switch state {
        case .hidden: question = ""
        case .asking: Announcer.say(Self.notice)
        case .working: Announcer.say("화면을 살펴보는 중")
        case .done: Announcer.say(describer.text)
        case .failed(let reason): Announcer.say(reason)
        }
    }

    static let notice = """
        지금 보이는 화면의 그림을 Claude(Anthropic)로 보내 설명을 받습니다. 로그인한 페이지라면 그 내용도 그림에 담깁니다. \
        비밀번호와 카드 칸, 다른 사이트의 프레임은 가리고 보냅니다. 이 맥의 Claude Code 로그인과 사용량을 씁니다.
        """
}
