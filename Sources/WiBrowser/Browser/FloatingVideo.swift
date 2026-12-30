import Observation
import WebKit

/// 영상을 맥의 작은 창(PiP)으로 띄운다. 사용자가 시킬 때만 그 페이지에서 영상을 찾는다.
@MainActor @Observable
final class FloatingVideo {
    enum Outcome { case opened, closed, noVideo, refused, busy }
    private(set) weak var tab: Tab?
    @ObservationIgnored private var isBusy = false
    /// 띄우는 중인 탭. 그사이 닫히거나 주인이 바뀌면 비운다.
    @ObservationIgnored private weak var opening: Tab?
    /// 띄울 때마다 바뀐다. 앞서 띄운 창의 소식이 늦게 와도 지금 창의 상태를 지우지 않는다.
    @ObservationIgnored private var turn = 0
    /// 창이 뜨거나 닫히는 움직임이 끝나기 전에 온 요청은 맥이 버린다.
    @ObservationIgnored private var readyAt = ContinuousClock.now

    /// 떠 있으면 닫고, 아니면 `tab`에서 가장 크게 보이는 영상을 띄운다.
    func toggle(_ tab: Tab?) async -> Outcome {
        guard !isBusy else { return .busy }
        isBusy = true
        defer { isBusy = false }
        try? await Task.sleep(until: readyAt)
        if let open = self.tab {
            await close(open)
            return .closed
        }
        guard let tab else { return .noVideo }
        opening = tab
        defer { opening = nil }
        // 답하지 않는 광고 프레임이 있어도 나머지에서 찾도록 한꺼번에 묻는다.
        let asked = await tab.webView.allFrames.map { ($0, answer(to: Self.measure, in: $0, of: tab.webView, within: .seconds(1))) }
        var best: (frame: WKFrameInfo?, area: Double) = (nil, 0)
        for (frame, area) in asked {
            let area = await first(area) ?? 0
            if area > best.area { best = (frame, area) }
        }
        guard best.area > 0, opening === tab else { return .noVideo }
        let isOpen = await first(answer(to: Self.open, in: best.frame, of: tab.webView, within: .seconds(4))) == 1
        readyAt = .now + .seconds(1)
        guard isOpen, opening === tab else {
            tab.webView.closeAllMediaPresentations {}
            return .refused
        }
        self.tab = tab
        turn += 1
        // 작은 창의 버튼으로 닫아도 알아챈다. 기다리는 동안 웹뷰를 붙잡지 않는다.
        let closed = answer(to: Self.untilClosed, in: best.frame, of: tab.webView)
        Task { [weak self, turn] in
            for await _ in closed {}
            if let self, self.turn == turn { self.tab = nil }
        }
        return .opened
    }

    /// 다른 페이지로 가면 작은 창도 닫힌다.
    func didLeavePage(of tab: Tab) {
        if self.tab === tab { self.tab = nil }
    }

    /// 탭을 닫거나 주인을 바꾸기 전에 부른다. 그대로 두면 닫은 페이지가 작은 창에서 계속 돈다.
    func didClose(_ tab: Tab) {
        if opening === tab { opening = nil }
        guard self.tab === tab else { return }
        self.tab = nil
        readyAt = .now + .seconds(1)
        tab.webView.closeAllMediaPresentations {}
    }

    /// WebKit이 닫으므로 페이지가 멈췄어도 된다.
    private func close(_ tab: Tab) async {
        self.tab = nil
        readyAt = .now + .seconds(1)
        let (done, signal) = AsyncStream.makeStream(of: Void.self)
        tab.webView.closeAllMediaPresentations { signal.finish() }
        end(signal, after: .seconds(3))
        for await _ in done {}
    }

    /// 스크립트의 답. 페이지가 멈춰 답하지 않으면 `limit` 뒤에 답 없이 끝난다.
    private func answer(to script: String, in frame: WKFrameInfo?, of webView: WKWebView, within limit: Duration? = nil) -> AsyncStream<Double> {
        let (answers, signal) = AsyncStream.makeStream(of: Double.self)
        webView.callAsyncJavaScript(Self.find + script, in: frame, in: Self.world) { result in
            if case .success(let value) = result { signal.yield((value as? NSNumber)?.doubleValue ?? 0) }
            signal.finish()
        }
        if let limit { end(signal, after: limit) }
        return answers
    }
    private func first(_ answers: AsyncStream<Double>) async -> Double? {
        for await answer in answers { return answer }
        return nil
    }
    private func end<T>(_ signal: AsyncStream<T>.Continuation, after limit: Duration) {
        Task {
            try? await Task.sleep(for: limit)
            signal.finish()
        }
    }

    private static let world = WKContentWorld.world(name: "wi-video")
    /// 재생 중인 영상을 먼저, 그다음 큰 것을 고른다. 페이지가 작은 창을 막은 영상은 뺀다.
    private static let find = """
        const videos = [];
        const walk = root => {
            for (const e of root.querySelectorAll('*')) {
                if (e instanceof HTMLVideoElement) videos.push(e);
                if (e.shadowRoot) walk(e.shadowRoot);
            }
        };
        walk(document);
        const score = v => {
            const box = v.getBoundingClientRect(), area = box.width * box.height;
            if (v.readyState < 1 || !v.videoWidth || v.disablePictureInPicture || !v.webkitSupportsPresentationMode?.('picture-in-picture')) return 0;
            return area * (v.paused ? 1 : 1000);
        };
        const best = videos.map(v => [score(v), v]).filter(x => x[0] > 0).sort((a, b) => b[0] - a[0])[0];
        const floats = v => v.webkitPresentationMode === 'picture-in-picture';

        """
    private static let measure = "return best ? best[0] : 0;"
    private static let open = """
        if (!best) return 0;
        const video = best[1], end = performance.now() + 3000;
        video.webkitSetPresentationMode('picture-in-picture');
        while (performance.now() < end && !floats(video)) await new Promise(r => setTimeout(r, 50));
        return floats(video) ? 1 : 0;
        """
    private static let untilClosed = """
        const shown = videos.find(floats);
        if (shown) await new Promise(done => shown.addEventListener('webkitpresentationmodechanged', () => {
            if (!floats(shown)) done();
        }));
        return 1;
        """
}

extension WKPreferences {
    /// 맥의 WKWebView는 작은 창이 꺼져 있고 켜는 공개 설정이 없어, WebKit 내부의 이름을 쓴다.
    func allowFloatingVideo(_ allows: Bool) {
        guard responds(to: Selector(("_setAllowsPictureInPictureMediaPlayback:"))) else { return }
        setValue(allows, forKey: "allowsPictureInPictureMediaPlayback")
    }
}

extension WKWebView {
    /// 페이지와, 그 안에 끼워 넣은 다른 사이트의 프레임. 목록을 얻지 못하면 맨 위 문서만 준다.
    fileprivate var allFrames: [WKFrameInfo?] {
        get async {
            guard responds(to: Selector(("_frames:"))) else { return [nil] }
            // 페이지가 멈췄으면 답이 오지 않는다.
            let (trees, signal) = AsyncStream.makeStream(of: NSObject?.self)
            let answer: @convention(block) (NSObject?) -> Void = { tree in
                nonisolated(unsafe) let tree = tree
                signal.yield(tree)
                signal.finish()
            }
            perform(Selector(("_frames:")), with: answer)
            Task {
                try? await Task.sleep(for: .seconds(1))
                signal.finish()
            }
            var root: NSObject?
            for await tree in trees { root = tree }
            func flat(_ node: NSObject) -> [WKFrameInfo?] {
                // 없는 이름을 읽으면 앱이 죽는다.
                func read(_ key: String) -> Any? { node.responds(to: Selector((key))) ? node.value(forKey: key) : nil }
                let info = (read("info") as? WKFrameInfo).map { [$0] } ?? []
                return info + (read("childFrames") as? [NSObject] ?? []).flatMap(flat)
            }
            let frames = root.map(flat) ?? []
            return frames.isEmpty ? [nil] : frames
        }
    }
}
