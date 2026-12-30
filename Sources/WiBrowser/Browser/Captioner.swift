import AVFoundation
import SoundAnalysis
import Speech

enum Caption: Equatable, Sendable {
    /// 말소리. 끝나지 않은 것은 다음 것으로 바뀐다.
    case words(String, isFinal: Bool)
    /// 음악이나 박수 같은 소리.
    case noise(String)
}

/// 소리를 글로 옮긴다. 이 맥 안에서만 하고 소리와 글을 남기지 않는다.
enum Captioner {
    static func isReady(_ language: String) async -> Bool {
        let wanted = Locale(identifier: language).identifier(.bcp47)
        return await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == wanted }
    }

    /// 그 말의 자료를 애플에서 내려받는다.
    static func prepare(_ language: String) async throws {
        // 앱마다 맡아 둘 수 있는 말의 수가 정해져 있다. 꽉 찼으면 다른 말을 놓는다.
        let wanted = Locale(identifier: language).identifier(.bcp47), held = await AssetInventory.reservedLocales
        if held.count >= AssetInventory.maximumReservedLocales, let other = held.first(where: { $0.identifier(.bcp47) != wanted }) {
            await AssetInventory.release(reservedLocale: other)
        }
        try await AssetInventory.assetInstallationRequest(supporting: [transcriber(language)])?.downloadAndInstall()
    }

    private static func transcriber(_ language: String) -> SpeechTranscriber {
        SpeechTranscriber(
            locale: Locale(identifier: language), transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
    }

    static func captions(_ sound: AsyncStream<Sound>, language: String) -> AsyncThrowingStream<Caption, any Error> {
        AsyncThrowingStream { output in
            let work = Task {
                do {
                    let transcriber = transcriber(language)
                    guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
                        throw CocoaError(.featureUnsupported)
                    }
                    let (input, feed) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(Sound.most))
                    let analyzer = SpeechAnalyzer(modules: [transcriber])
                    try await analyzer.start(inputSequence: input)
                    try await withThrowingTaskGroup(of: Void.self) { group in
                        group.addTask {
                            var shaper: Shaper?
                            var noises: NoiseFinder?
                            for await piece in sound {
                                // 스피커를 바꾸면 소리의 꼴도 바뀐다.
                                if shaper?.from != piece.buffer.format {
                                    shaper = Shaper(from: piece.buffer.format, to: format)
                                    noises = NoiseFinder(piece.buffer.format) { output.yield(.noise($0)) }
                                }
                                noises?.listen(piece.buffer)
                                if let shaped = shaper?.shape(piece.buffer) { feed.yield(AnalyzerInput(buffer: shaped)) }
                            }
                            feed.finish()
                            if Task.isCancelled { await analyzer.cancelAndFinishNow() } else { try await analyzer.finalizeAndFinishThroughEndOfInput() }
                        }
                        group.addTask {
                            for try await result in transcriber.results {
                                output.yield(.words(String(result.text.characters), isFinal: result.isFinal))
                            }
                        }
                        try await group.waitForAll()
                    }
                    output.finish()
                } catch { output.finish(throwing: error) }
            }
            output.onTermination = { _ in work.cancel() }
        }
    }
}

/// 받은 소리를 음성 인식이 바라는 꼴로 바꾼다.
private final class Shaper {
    let from: AVAudioFormat
    private let to: AVAudioFormat
    private let converter: AVAudioConverter

    init?(from: AVAudioFormat, to: AVAudioFormat) {
        guard let converter = AVAudioConverter(from: from, to: to) else { return nil }
        converter.primeMethod = .none
        (self.from, self.to, self.converter) = (from, to, converter)
    }

    func shape(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let room = AVAudioFrameCount((Double(buffer.frameLength) * to.sampleRate / from.sampleRate).rounded(.up)) + 32
        guard let shaped = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: room) else { return nil }
        nonisolated(unsafe) var next: AVAudioPCMBuffer? = buffer
        let status = converter.convert(to: shaped, error: nil) { _, state in
            defer { next = nil }
            state.pointee = next == nil ? .noDataNow : .haveData
            return next
        }
        return status == .error || shaped.frameLength == 0 ? nil : shaped
    }
}

/// 말이 아닌 소리를 알아낸다.
final class NoiseFinder: NSObject, SNResultsObserving {
    private let analyzer: SNAudioStreamAnalyzer
    private let found: (String) -> Void
    private var position = AVAudioFramePosition(0)

    init?(_ format: AVAudioFormat, _ found: @escaping (String) -> Void) {
        guard let request = try? SNClassifySoundRequest(classifierIdentifier: .version1) else { return nil }
        analyzer = SNAudioStreamAnalyzer(format: format)
        self.found = found
        super.init()
        request.windowDuration = CMTime(seconds: 1.5, preferredTimescale: 1000)
        request.overlapFactor = 0.3
        guard (try? analyzer.add(request, withObserver: self)) != nil else { return nil }
    }

    func listen(_ buffer: AVAudioPCMBuffer) {
        analyzer.analyze(buffer, atAudioFramePosition: position)
        position += AVAudioFramePosition(buffer.frameLength)
    }

    func request(_ request: any SNRequest, didProduce result: any SNResult) {
        // 말소리가 뒤섞여도 함께 나는 소리를 알아야 한다. 이름을 아는 것 가운데 가장 뚜렷한 것을 고른다.
        guard let result = result as? SNClassificationResult,
            let best = result.classifications.first(where: { Self.names[$0.identifier] != nil }), best.confidence > 0.6
        else { return }
        found(Self.names[best.identifier]!)
    }

    static let names = [
        "music": "음악", "singing": "노래", "applause": "박수", "clapping": "박수", "cheering": "환호", "laughter": "웃음", "crying_sobbing": "울음",
        "baby_crying": "아기 울음", "screaming": "비명", "shout": "외침", "gasp": "놀란 숨소리", "cough": "기침", "sneeze": "재채기", "whistling": "휘파람",
        "dog_bark": "개 짖는 소리", "cat_meow": "고양이 소리", "bird": "새소리", "door_bell": "초인종", "knock": "문 두드리는 소리", "door_slam": "문 닫히는 소리",
        "telephone_bell_ringing": "전화벨", "ringtone": "전화벨", "alarm_clock": "알람", "siren": "사이렌", "smoke_detector": "화재 경보", "car_horn": "경적",
        "glass_breaking": "유리 깨지는 소리", "gunshot_gunfire": "총소리", "fireworks": "불꽃놀이", "thunder": "천둥", "rain": "빗소리", "wind": "바람 소리",
        "sea_waves": "파도 소리", "helicopter": "헬리콥터", "engine": "엔진 소리", "crowd": "사람들 소리",
    ]
}
