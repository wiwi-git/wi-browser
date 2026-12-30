import Foundation
import Observation
import WiProtocol

/// 웹에서 나는 소리를 바로 글로 보인다. 자막이 없는 영상을 소리 없이 볼 수 있게 한다.
@MainActor @Observable
final class LiveCaptions {
    enum State: Equatable { case off, needsDownload, downloading, on, failed(String) }
    enum Language: String, Codable, CaseIterable, Identifiable {
        case korean = "ko-KR", english = "en-US", japanese = "ja-JP", chinese = "zh-CN", spanish = "es-ES", french = "fr-FR", german = "de-DE"
        var id: Self { self }
        var label: String {
            switch self {
            case .korean: "한국어"
            case .english: "영어"
            case .japanese: "일본어"
            case .chinese: "중국어"
            case .spanish: "스페인어"
            case .french: "프랑스어"
            case .german: "독일어"
            }
        }
    }
    struct Settings: Codable, Equatable {
        var language = Language.korean
        var size = 24.0
    }
    typealias Maker = @Sendable (AsyncStream<Sound>, String) -> AsyncThrowingStream<Caption, any Error>

    static let sizes = [18.0, 24, 32, 42, 56]
    private(set) var state = State.off
    private(set) var settings: Settings
    private(set) var isUnsaved = false
    /// 말이 끝난 자막과 아직 바뀔 수 있는 자막.
    private(set) var spoken = ""
    private(set) var draft = ""
    /// 방금 난 말 아닌 소리.
    private(set) var noise: String?
    /// 켠 뒤로 소리가 난다는데 한 번도 들어오지 않았다. 권한이 없으면 macOS는 오류 대신 조용한 소리를 준다.
    private(set) var isDeaf = false
    /// 켰는데 소리 나는 탭이 없다. 음소거한 영상도 그렇다.
    private(set) var isIdle = false

    /// 소리를 내는 프로세스와, 지금 소리가 나는지.
    @ObservationIgnored var player: () -> (process: pid_t?, isPlaying: Bool) = { (nil, false) }
    /// 소리를 살피는 틈.
    @ObservationIgnored var beat = Duration.seconds(1)
    @ObservationIgnored var makeSource: @MainActor () -> any SoundSource = { SoundTap() }
    @ObservationIgnored var makeCaptions: Maker = Captioner.captions
    @ObservationIgnored var isReady: @Sendable (String) async -> Bool = Captioner.isReady
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var quieting: Task<Void, Never>?
    @ObservationIgnored private var clearing: Task<Void, Never>?
    /// 말이 그친 뒤 자막을 지울 때까지.
    @ObservationIgnored var lingers = Duration.seconds(10)
    @ObservationIgnored private let file: PrivateFile<Settings>

    init(paths: AppPaths) {
        file = PrivateFile(path: paths.captions, paths: paths)
        settings = file.read() ?? Settings()
    }

    func start() {
        stop()
        state = .on
        work = Task {
            let language = settings.language.rawValue
            let ready = await isReady(language)
            guard !Task.isCancelled else { return }
            if ready { await listen(language) } else { state = .needsDownload }
        }
    }

    /// 고른 말의 자료를 내려받아 시작한다.
    func download() {
        work?.cancel()
        state = .downloading
        work = Task {
            do {
                try await Captioner.prepare(settings.language.rawValue)
                if !Task.isCancelled { start() }
            } catch {
                if !Task.isCancelled { state = .failed("\(settings.language.label) 자료를 내려받지 못했습니다. 인터넷 연결과 디스크의 빈 자리를 확인해 주세요. (\(error.localizedDescription))") }
            }
        }
    }

    func stop() {
        work?.cancel()
        quieting?.cancel()
        clearing?.cancel()
        work = nil
        state = .off
        (spoken, draft, noise, isDeaf, isIdle) = ("", "", nil, false, false)
    }

    func choose(_ language: Language) {
        save(.init(language: language, size: settings.size))
        if state != .off { start() }
    }
    func canResize(_ step: Int) -> Bool { Self.sizes.indices.contains(sizeIndex + step) }
    func resize(_ step: Int) { if canResize(step) { save(.init(language: settings.language, size: Self.sizes[sizeIndex + step])) } }
    func setSize(_ size: Double) { save(.init(language: settings.language, size: size)) }
    private var sizeIndex: Int { Self.sizes.lastIndex { $0 <= settings.size } ?? 0 }
    private func save(_ new: Settings) {
        settings = new
        isUnsaved = !file.write(new)
    }

    private func listen(_ language: String) async {
        let source = makeSource()
        let following = Task { await follow(source) }
        defer {
            following.cancel()
            Task { await source.stop() }
        }
        do {
            for try await caption in makeCaptions(source.sound, language) {
                if Task.isCancelled { return }
                show(caption)
            }
            if !Task.isCancelled, state == .on { state = .failed("자막이 멈췄습니다. 다시 켜 주세요.") }
        } catch {
            if !Task.isCancelled { state = .failed("자막을 만들지 못했습니다. 다시 켜 주세요.") }
        }
    }

    /// 소리를 내는 프로세스는 처음 소리가 날 때 생기고, 스피커도 도중에 바뀐다.
    private func follow(_ source: any SoundSource) async {
        var silent = 0, idle = 0, failures = 0, hasHeard = false
        while !Task.isCancelled {
            let (process, isPlaying) = player()
            var isListening = false
            do {
                if let process { isListening = try await source.follow(process) }
                failures = 0
            } catch {
                // 스피커를 바꾸는 순간에는 잠깐 안 될 수 있다.
                failures += 1
                if failures >= 5, !Task.isCancelled { return fail(error.localizedDescription) }
            }
            if await source.heardSomething() { hasHeard = true }
            if Task.isCancelled { return }
            // 한 번이라도 들었으면 권한은 있다. 지금 조용한 것은 영상이 조용한 것이다.
            silent = isListening && isPlaying && !hasHeard ? silent + 1 : 0
            idle = isPlaying ? 0 : idle + 1
            (isDeaf, isIdle) = (silent >= 8, idle >= 4)
            try? await Task.sleep(for: beat)
        }
    }

    private func fail(_ reason: String) {
        guard state == .on else { return }
        stop()
        state = .failed(reason)
    }

    private func show(_ caption: Caption) {
        switch caption {
        case .words(let text, let isFinal):
            draft = isFinal ? "" : text
            // 화면에 보일 만큼만 들고 있는다.
            if isFinal { spoken = Self.tail(spoken + " " + text, 400) }
            // 지나간 말이 지금 화면의 말로 보이지 않게 한다.
            clearing?.cancel()
            clearing = Task {
                try? await Task.sleep(for: lingers)
                if !Task.isCancelled { (spoken, draft) = ("", "") }
            }
        case .noise(let name):
            noise = name
            quieting?.cancel()
            quieting = Task {
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { noise = nil }
            }
        }
    }

    /// 큰 글자일수록 적게 보인다.
    var shown: String { Self.tail(spoken + " " + draft, Int(3600 / settings.size)) }

    /// 뒤쪽만 남긴다. 낱말 가운데서 자르지 않는다.
    static func tail(_ text: String, _ limit: Int) -> String {
        let clean = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard clean.count > limit else { return clean }
        let end = clean.suffix(limit)
        return String(end.firstIndex(of: " ").map { end[end.index(after: $0)...] } ?? end)
    }
}
