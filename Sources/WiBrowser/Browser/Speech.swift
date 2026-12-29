import AVFoundation

/// 글을 소리로 읽는다. 시험에서는 소리를 내지 않는 것으로 바꿔 끼운다.
@MainActor
protocol Speech: AnyObject {
    /// 끝까지 읽었을 때만 `done`을 부른다.
    func speak(_ text: String, language: String, speed: Double, done: @escaping @MainActor () -> Void)
    func pause()
    func resume()
    func stop()
}

/// macOS의 목소리. 이 맥 안에서 만들어 글이 밖으로 나가지 않는다.
@MainActor
final class SystemSpeech: NSObject, Speech, AVSpeechSynthesizerDelegate {
    /// 시험에서는 0으로 두어 소리를 내지 않는다.
    var volume: Float = 1
    private lazy var synthesizer: AVSpeechSynthesizer = {
        let new = AVSpeechSynthesizer()
        new.delegate = self
        return new
    }()
    private var current: (id: ObjectIdentifier, done: @MainActor () -> Void)?

    func speak(_ text: String, language: String, speed: Double, done: @escaping @MainActor () -> Void) {
        stop()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.voice(language)
        utterance.volume = volume
        utterance.rate = Self.rate(speed)
        current = (ObjectIdentifier(utterance), done)
        synthesizer.speak(utterance)
    }
    func pause() { synthesizer.pauseSpeaking(at: .immediate) }
    func resume() { synthesizer.continueSpeaking() }
    func stop() {
        current = nil
        synthesizer.stopSpeaking(at: .immediate)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            // 이미 다른 문장으로 넘어갔으면 앞 문장의 끝은 버린다.
            guard let current = self.current, current.id == id else { return }
            self.current = nil
            current.done()
        }
    }

    /// `rate`는 빠르기에 비례하지 않는다. 같은 문장을 만들어 길이를 재서 정했다.
    static func rate(_ speed: Double) -> Float {
        switch speed {
        case ..<1: 0.4
        case ..<1.3: 0.5
        case ..<1.6: 0.55
        case ..<2: 0.6
        default: 0.68
        }
    }

    private static func voice(_ language: String) -> AVSpeechSynthesisVoice? {
        let full = ["en": "en-US", "zh-Hans": "zh-CN", "zh-Hant": "zh-TW", "pt": "pt-BR", "es": "es-ES", "fr": "fr-FR"][language] ?? language
        return AVSpeechSynthesisVoice(language: full)
            ?? AVSpeechSynthesisVoice.speechVoices().first { $0.language.hasPrefix(language.prefix { $0 != "-" }) }
    }
}
