import AppKit
import AVFoundation
import CoreAudio
import Foundation
import SoundAnalysis
import SwiftUI
import Testing
import WebKit
import WiProtocol

@testable import WiBrowser

@MainActor private final class RecordedSource: SoundSource {
    nonisolated let sound: AsyncStream<Sound>
    let output: AsyncStream<Sound>.Continuation
    var followed: [pid_t] = []
    /// 앞으로 몇 번 실패할지.
    var failures = 0
    var isLoud = false
    var isStopped = false
    init() { (sound, output) = AsyncStream.makeStream() }
    func follow(_ process: pid_t) throws -> Bool {
        followed.append(process)
        if failures > 0 {
            failures -= 1
            throw SoundTap.Problem(code: 1)
        }
        return true
    }
    func heardSomething() -> Bool { isLoud }
    func stop() {
        isStopped = true
        output.finish()
    }
}

/// 실시간 자막과 소리 나는 탭. 소리를 내지 않고, 시스템 오디오 권한도 묻지 않는다.
extension BrowserTests {
    /// 맥의 목소리를 스피커로 내지 않고 받아 온다.
    private func recorded(_ text: String) async -> [Sound] {
        let voice = AVSpeechSynthesizer(), utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "ko-KR")
        let (pieces, output) = AsyncStream<Sound>.makeStream()
        voice.write(utterance) { buffer in
            guard let buffer = buffer as? AVAudioPCMBuffer, buffer.frameLength > 0 else { return output.finish() }
            output.yield(Sound(buffer: buffer))
        }
        var all: [Sound] = []
        for await piece in pieces { all.append(piece) }
        withExtendedLifetime(voice) {}
        return all
    }

    @Test func 말소리와_음악을_글로_옮긴다() async throws {
        guard await Captioner.isReady("ko-KR") else { return }
        let (sound, feed) = AsyncStream<Sound>.makeStream()
        for piece in await recorded("오늘 서울의 날씨는 맑고 기온은 이십 도입니다. 내일은 비가 내리겠습니다.") { feed.yield(piece) }
        // 도 미 솔을 겹친 소리. 꼴이 다른 소리가 이어져도 된다.
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!, chord = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000 * 6)!
        chord.frameLength = 48000 * 6
        for i in 0..<Int(chord.frameLength) {
            let t = Double(i) / 48000, fade = exp(-3 * t.truncatingRemainder(dividingBy: 0.5))
            chord.floatChannelData![0][i] = Float([261.6, 329.6, 392.0, 523.2].map { sin(2 * .pi * $0 * t) + sin(4 * .pi * $0 * t) / 3 }.reduce(0, +) * 0.12 * fade)
        }
        feed.yield(Sound(buffer: chord))
        feed.finish()
        var words = "", drafts = 0, noises: Set<String> = []
        for try await caption in Captioner.captions(sound, language: "ko-KR") {
            switch caption {
            case .words(let text, true): words += text
            case .words: drafts += 1
            case .noise(let name): noises.insert(name)
            }
        }
        print("자막:", words, "| 도중", drafts, "| 소리", noises)
        #expect(words.contains("날씨") && words.contains("내일") && drafts > 0)
        #expect(noises.contains("음악"))
        let known = Set(try SNClassifySoundRequest(classifierIdentifier: .version1).knownClassifications)
        #expect(NoiseFinder.names.keys.filter { !known.contains($0) } == [])
    }

    @Test func 자막을_켜고_끄고_기억한다() async throws {
        let captions = LiveCaptions(paths: store.paths), source = RecordedSource()
        let (made, output) = AsyncThrowingStream<Caption, any Error>.makeStream()
        captions.makeSource = { source }
        captions.makeCaptions = { _, _ in made }
        captions.isReady = { $0 != "ja-JP" }
        captions.player = { (42, true) }
        captions.start()
        await eventually("따라감") { source.followed.first == 42 }
        output.yield(.words("안녕하", isFinal: false))
        await eventually("도중") { captions.shown == "안녕하" }
        output.yield(.words("안녕하세요.", isFinal: true))
        output.yield(.words(" 반갑", isFinal: false))
        output.yield(.noise("박수"))
        await eventually("이어짐") { captions.shown == "안녕하세요. 반갑" && captions.noise == "박수" }
        captions.lingers = .milliseconds(50)
        output.yield(.words(" 반갑습니다.", isFinal: true))
        await eventually("그친 뒤 지움") { captions.shown.isEmpty }
        captions.resize(1)
        captions.choose(.japanese)
        await eventually("자료 없음") { captions.state == .needsDownload }
        await eventually("놓음") { source.isStopped }
        #expect(captions.shown.isEmpty)
        captions.stop()
        #expect(captions.state == .off)
        let next = LiveCaptions(paths: store.paths)
        #expect(next.settings == .init(language: .japanese, size: 32) && next.state == .off)
        #expect(LiveCaptions.tail("하나 둘 셋 넷", 4) == "셋 넷" && LiveCaptions.tail("하나 둘", 9) == "하나 둘")

        // 소리를 받지 못하면 이유를 보인다.
        let broken = RecordedSource()
        broken.failures = 100
        let failing = LiveCaptions(paths: store.paths)
        failing.makeSource = { broken }
        failing.makeCaptions = { _, _ in AsyncThrowingStream { _ in } }
        failing.isReady = { _ in true }
        failing.player = { (42, true) }
        failing.beat = .milliseconds(10)
        failing.start()
        await eventually("실패") { if case .failed(let reason) = failing.state { reason.contains("시스템 설정") } else { false } }
        await eventually("놓음") { broken.isStopped }
        #expect(broken.followed.count == 5, "몇 번은 다시 해 본다")
    }

    @Test func 조용한_영상과_음소거와_권한을_가린다() async throws {
        let captions = LiveCaptions(paths: store.paths)
        let source = RecordedSource()
        var isPlaying = true
        captions.makeSource = { source }
        captions.makeCaptions = { _, _ in AsyncThrowingStream { _ in } }
        captions.isReady = { _ in true }
        captions.player = { (42, isPlaying) }
        captions.beat = .milliseconds(10)
        // 한 번도 듣지 못하면 권한을 의심한다. 잠깐 실패해도 끄지 않는다.
        source.failures = 3
        captions.start()
        await eventually("못 들음") { captions.isDeaf }
        #expect(captions.state == .on)
        source.isLoud = true
        await eventually("들음") { !captions.isDeaf }
        // 들은 뒤의 조용함은 영상이 조용한 것이다.
        source.isLoud = false
        try await Task.sleep(for: .milliseconds(400))
        #expect(!captions.isDeaf && !captions.isIdle)
        isPlaying = false
        await eventually("소리 나는 탭 없음") { captions.isIdle && !captions.isDeaf }
        captions.stop()
        #expect(!captions.isIdle && captions.state == .off)
    }

    @Test func 마이크가_열리지_않게_탭만_담는다() throws {
        let made = SoundTap.composition(UUID())
        #expect((made[kAudioAggregateDeviceSubDeviceListKey] as? [String])?.isEmpty == true && made[kAudioAggregateDeviceMainSubDeviceKey] == nil)
        #expect(made[kAudioAggregateDeviceIsPrivateKey] as? Bool == true && made[kAudioAggregateDeviceTapAutoStartKey] == nil)
        #expect((made[kAudioAggregateDeviceTapListKey] as? [[String: Any]])?.count == 1)
    }

    @Test func 가장_큰_자막도_전체_화면_창에_들어간다() async throws {
        let captions = LiveCaptions(paths: store.paths)
        let (made, output) = AsyncThrowingStream<Caption, any Error>.makeStream()
        captions.makeSource = { RecordedSource() }
        captions.makeCaptions = { _, _ in made }
        captions.isReady = { _ in true }
        captions.start()
        for _ in 0..<5 { captions.resize(1) }
        output.yield(.words(String(repeating: "길게 이어지는 말소리를 크게 적는다. ", count: 20), isFinal: true))
        output.yield(.noise("음악"))
        await eventually("자막") { captions.noise != nil }
        let frame = CaptionPanel.frame(in: NSRect(x: 0, y: 0, width: 1280, height: 800))
        let size = ImageRenderer(content: CaptionBar(captions: captions).environment(browser.hints).frame(width: frame.width)).nsImage?.size
        #expect(captions.settings.size == 56 && size!.height > 200 && size!.height <= frame.height, "\(size!) \(frame)")
        captions.stop()
    }

    @Test func 전체_화면의_자막_창은_앱을_앞으로_가져오지_않는다() {
        let panel = browser.captionPanel.panel
        #expect(panel.styleMask.contains(.nonactivatingPanel) && panel.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]))
        #expect(browser.captionedFullscreen == nil && !panel.isVisible)
        let screen = NSRect(x: 100, y: 50, width: 1440, height: 900), frame = CaptionPanel.frame(in: screen)
        #expect(screen.contains(frame) && frame.midX == screen.midX)
        #expect(NSRect(x: 0, y: 0, width: 600, height: 400).contains(CaptionPanel.frame(in: NSRect(x: 0, y: 0, width: 600, height: 400))))
    }

    /// 거의 들리지 않는 소리를 낸다.
    @Test func 소리_나는_탭을_안다() async throws {
        let server = try await TestServer(["/a": (html, "<!doctype html><title>소리</title><p>글")])
        let tab = store.selected!
        tab.webView.load(URLRequest(url: server.url("/a")))
        await eventually("페이지") { tab.title == "소리" && !tab.isLoading }
        #expect(!tab.isPlayingSound)
        _ = try await tab.webView.callAsyncJavaScript("""
            const c = window.c = new AudioContext(), o = c.createOscillator(), g = c.createGain();
            g.gain.value = 0.0005; o.connect(g).connect(c.destination); o.start(); c.resume();
            """, contentWorld: .page)
        await eventually("소리") { tab.isPlayingSound }
        #expect(tab.webView.soundProcess != nil && store.captions.player().isPlaying)
        await eventually("소리 목록") { tab.webView.soundProcess.flatMap(SoundTap.object) != nil }
        _ = try await tab.webView.callAsyncJavaScript("await window.c.close()", contentWorld: .page)
        await eventually("그침") { !tab.isPlayingSound }
    }
}
