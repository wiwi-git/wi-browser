import AVFoundation
import Foundation
import Testing

@testable import WiBrowser

/// 영상 작은 창.
extension BrowserTests {
    /// 시험할 때 만드는 1초짜리 영상.
    private func movie() async throws -> String {
        let file = URL(filePath: NSTemporaryDirectory() + "wi-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: file) }
        let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 240,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<10 {
            var pixels: CVPixelBuffer?
            CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pixels)
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            adaptor.append(pixels!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
        }
        input.markAsFinished()
        await writer.finishWriting()
        return "data:video/mp4;base64," + (try Data(contentsOf: file)).base64EncodedString()
    }

    @Test func 다른_사이트의_프레임에_든_영상도_작은_창으로_띄운다() async throws {
        let video = "<video muted loop autoplay width=400 src='\(try await movie())'></video><script>document.querySelector('video').onplaying = () => parent.postMessage('재생', '*')</script>"
        let server = try await TestServer([
            "/": (html, "<title>준비</title><script>onmessage = e => document.title = e.data</script><iframe id=f width=500 height=400 allow=autoplay></iframe><script>f.src = 'http://localhost:' + location.port + '/v'</script>"),
            "/v": (html, video), "/none": (html, "<title>없음</title>"), "/stuck": (html, "<title>멈춤</title>"),
        ])
        browser.window.contentView?.layoutSubtreeIfNeeded()
        browser.window.orderFront(nil)
        defer { browser.window.orderOut(nil) }
        let tab = store.selected!, floating = store.floatingVideo
        tab.webView.load(URLRequest(url: server.url("/")))
        await eventually("재생") { tab.title == "재생" }
        #expect(await floating.toggle(tab) == .opened && floating.tab === tab)
        #expect(await floating.toggle(tab) == .closed && floating.tab == nil)

        // 다른 페이지로 가면 창이 닫힌 것을 안다.
        #expect(await floating.toggle(tab) == .opened)
        tab.webView.load(URLRequest(url: server.url("/none")))
        await eventually("닫힌 것을 안다") { floating.tab == nil }
        await eventually("영상 없는 페이지") { tab.title == "없음" && !tab.isLoading }
        #expect(await floating.toggle(tab) == .noVideo)
        // 페이지가 멈춰 답하지 않아도 기능까지 잠기지 않는다.
        tab.webView.load(URLRequest(url: server.url("/stuck")))
        await eventually("멈춘 페이지") { tab.title == "멈춤" && !tab.isLoading }
        tab.webView.evaluateJavaScript("const end = Date.now() + 6000; while (Date.now() < end); 0", completionHandler: nil)
        let started = Date.now
        #expect(await floating.toggle(tab) == .noVideo && Date.now.timeIntervalSince(started) < 4)
        try await Task.sleep(for: .seconds(4))
        // 탭을 닫으면 작은 창도 닫힌다.
        tab.webView.load(URLRequest(url: server.url("/v")))
        await eventually("영상") { tab.url?.path() == "/v" && !tab.isLoading }
        try await Task.sleep(for: .milliseconds(500))
        #expect(await floating.toggle(tab) == .opened)
        func mode() async -> String? { try? await tab.webView.evaluateJavaScript("document.querySelector('video').webkitPresentationMode") as? String }
        #expect(await mode() == "picture-in-picture")
        store.close(tab)
        try await Task.sleep(for: .seconds(1))
        #expect(floating.tab == nil)
        #expect(await mode() == "inline")
        // AI의 탭은 창을 띄우지 못한다.
        let ai = agents.open(server.url("/v"), for: Session(id: 1))
        await eventually("AI 탭") { !ai.isLoading && ai.url != nil }
        try await Task.sleep(for: .milliseconds(500))
        #expect(await floating.toggle(ai) == .noVideo)
    }
}
