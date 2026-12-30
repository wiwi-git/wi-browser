import Foundation
import NaturalLanguage
import Observation
import WebKit
import WiProtocol

/// 페이지의 본문을 한 문장씩 소리로 읽고, 읽는 문장을 페이지에 칠한다.
@MainActor @Observable
final class ReadAloud {
    /// `preparing`은 본문을 뽑고 문장으로 나누는 동안이다.
    enum State { case idle, preparing, reading, paused }
    struct Sentence: Equatable {
        let text: String
        let block: Int
        /// 문단 안의 자리. JavaScript와 같은 UTF-16으로 센다.
        let range: NSRange
        let language: String
    }
    private struct Settings: Codable { var speed: SpeechSpeed }

    private(set) var state = State.idle
    private(set) var sentences: [Sentence] = []
    private(set) var index = 0
    /// 읽고 있는 탭과 그 제목.
    private(set) var tabID: Int?
    private(set) var title = ""
    /// 읽지 못한 이유.
    private(set) var problem: Notice?
    private(set) var speed: SpeechSpeed
    private(set) var isUnsaved = false

    @ObservationIgnored var speech: any Speech = SystemSpeech()
    @ObservationIgnored private weak var webView: WKWebView?
    @ObservationIgnored private var token = ""
    /// 글이 길어 뒤를 잘랐다.
    @ObservationIgnored private var isCut = false
    /// AI가 쓰는 탭은 스크롤하지 않는다. AI가 누르려던 자리가 움직인다.
    @ObservationIgnored private var scrolls = true
    /// 기다리는 사이에 멈추거나 다른 문장으로 옮겼는지 가린다.
    @ObservationIgnored private var turn = 0
    /// 지금 문장이 목소리에 넘어가 있다. 아니면 이어 읽을 때 문장 처음부터 읽는다.
    @ObservationIgnored private var isSpeaking = false
    @ObservationIgnored private let file: PrivateFile<Settings>

    init(paths: AppPaths) {
        file = PrivateFile(path: paths.readAloud, paths: paths)
        speed = file.read()?.speed ?? .normal
    }

    func start(_ tab: Tab) async {
        stop()
        problem = nil
        guard !tab.isBlank, tab.loadError == nil, !tab.page.isUnsafe else { return problem = Notice("읽을 페이지가 없습니다.") }
        let mine = turn, webView = tab.webView
        // 본문을 뽑는 사이에 탭을 닫거나 옮겨도 멈출 수 있게 먼저 정한다.
        self.webView = webView
        scrolls = tab.rules.belongsToUser
        (tabID, title, state) = (tab.id, tab.label, .preparing)
        let article = try? await ArticleScript.article(in: webView)
        guard mine == turn else { return }
        // 긴 글은 나누는 데 몇 초가 걸린다. 그동안 창이 멈추지 않게 다른 곳에서 한다.
        let found = await Task.detached { article.map { Self.sentences($0.blocks, page: $0.language) } ?? [] }.value
        guard mine == turn else { return }
        guard let article, !found.isEmpty else { return stop(because: "이 페이지에서 읽을 본문을 찾지 못했습니다.") }
        token = article.token
        isCut = article.isCut
        sentences = found
        read(found.firstIndex { $0.block >= article.start } ?? 0)
    }

    func isOn(_ tab: Tab?) -> Bool { state != .idle && tab?.id == tabID }

    func toggle() {
        switch state {
        case .idle: break
        case .preparing: stop()
        case .reading:
            state = .paused
            speech.pause()
        case .paused:
            state = .reading
            if isSpeaking { speech.resume() } else { read(index) }
        }
    }

    /// 앞뒤로 몇 문장을 옮긴다.
    func move(_ step: Int) {
        guard state == .reading || state == .paused, sentences.indices.contains(index + step) else { return }
        read(index + step)
    }

    func setSpeed(_ new: SpeechSpeed) {
        speed = new
        isUnsaved = !file.write(Settings(speed: new))
        // 읽던 문장부터 새 빠르기로 읽는다.
        if state == .reading { read(index) } else { isSpeaking = false }
    }

    func stop() {
        turn += 1
        if state != .idle { speech.stop() }
        state = .idle
        if let webView { ArticleScript.clear(in: webView) }
        webView = nil
        sentences = []
        index = 0
        tabID = nil
    }

    private func stop(because reason: String) {
        stop()
        problem = Notice(reason)
    }

    /// 탭이 닫혔거나 다른 문서로 바뀌었다.
    func stop(for closed: WKWebView) { if webView === closed { stop() } }
    func dismissProblem() { problem = nil }

    private func read(_ next: Int) {
        turn += 1
        speech.stop()
        isSpeaking = false
        index = next
        state = .reading
        let mine = turn, sentence = sentences[next]
        Task {
            guard let webView, await ArticleScript.mark(sentence.range, block: sentence.block, token: token, scrolls: scrolls, in: webView) else {
                if mine == turn { stop(because: "페이지의 내용이 바뀌어 읽기를 멈췄습니다.") }
                return
            }
            guard mine == turn, state == .reading else { return }
            isSpeaking = true
            speech.speak(sentence.text, language: sentence.language, speed: speed) { [weak self] in
                guard let self, mine == turn else { return }
                guard sentences.indices.contains(index + 1) else {
                    return isCut ? stop(because: "글이 아주 길어 여기까지만 읽었습니다. 이어서 들으려면 다음 글을 골라 두고 다시 읽기를 누르세요.") : stop()
                }
                if state == .reading { return read(index + 1) }
                // 문장이 끝나는 순간에 멈췄다. 이어 읽을 때 다음 문장부터 읽는다.
                index += 1
                isSpeaking = false
            }
        }
    }

    /// 문단을 문장으로 나누고 말을 알아낸다. 짧은 문단은 잘못 알아보기 쉬워 페이지의 말을 따른다.
    /// 영어와 핀란드어처럼 같은 글자를 쓰는 말끼리는 더 길어야 가릴 수 있다.
    nonisolated static func sentences(_ blocks: [String], page: String) -> [Sentence] {
        func language(_ text: String) -> String? {
            let recognizer = NLLanguageRecognizer()
            // 앞부분이면 알 수 있다. 긴 문단이 많으면 다 보는 데 오래 걸린다.
            recognizer.processString(String(text.prefix(400)))
            return recognizer.languageHypotheses(withMaximum: 1).first { $0.value > 0.9 }?.key.rawValue
        }
        let whole = language(String(blocks.joined(separator: "\n").prefix(4000))) ?? (page.isEmpty ? "ko" : page)
        func isLatin(_ text: String) -> Bool {
            let letters = text.unicodeScalars.filter(\.properties.isAlphabetic)
            return letters.count { $0.value < 0x250 } * 2 > letters.count
        }
        let isLatinPage = isLatin(String(blocks.joined().prefix(4000)))
        let tokenizer = NLTokenizer(unit: .sentence)
        return blocks.enumerated().flatMap { block, text -> [Sentence] in
            let spoken = text.count < (isLatin(text) && isLatinPage ? 120 : 20) ? whole : language(text) ?? whole
            tokenizer.string = text
            return tokenizer.tokens(for: text.startIndex..<text.endIndex).compactMap { range in
                let clean = text[range].split(whereSeparator: \.isWhitespace).joined(separator: " ")
                guard clean.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
                return Sentence(text: clean, block: block, range: NSRange(range, in: text), language: spoken)
            }
        }
    }
}
