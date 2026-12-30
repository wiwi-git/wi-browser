import Observation
import WebKit

/// 영상을 맥의 작은 창(PiP)으로 띄운다. 사용자가 시킬 때만 그 페이지에서 영상을 찾는다.
@MainActor @Observable
final class FloatingVideo {
    enum Outcome { case opened, closed, noVideo, refused, busy }
    private(set) weak var tab: Tab?
    @ObservationIgnored private var isBusy = false
    /// 창이 뜨거나 닫히는 움직임이 끝나기 전에 온 요청은 맥이 버린다.
    @ObservationIgnored private var readyAt = ContinuousClock.now

    /// 떠 있으면 닫고, 아니면 `tab`에서 가장 크게 보이는 영상을 띄운다.
    func toggle(_ tab: Tab?) async -> Outcome {
        guard !isBusy else { return .busy }
        isBusy = true
        defer { isBusy = false }
        try? await Task.sleep(until: readyAt)
        if let open = self.tab {
            self.tab = nil
            for frame in await open.webView.allFrames where await run(Self.close, in: frame, of: open.webView) == 1 {
                readyAt = .now + .seconds(1)
                return .closed
            }
            // 방금 닫혔다. 새로 띄운다.
        }
        guard let tab else { return .noVideo }
        var best: (frame: WKFrameInfo?, area: Double) = (nil, 0)
        for frame in await tab.webView.allFrames {
            let area = await run(Self.measure, in: frame, of: tab.webView)
            if area > best.area { best = (frame, area) }
        }
        guard best.area > 0 else { return .noVideo }
        guard await run(Self.open, in: best.frame, of: tab.webView) == 1 else { return .refused }
        self.tab = tab
        readyAt = .now + .seconds(1)
        // 작은 창의 버튼으로 닫아도 알아챈다.
        Task { [weak self, weak tab] in
            guard let webView = tab?.webView else { return }
            _ = await self?.run(Self.untilClosed, in: best.frame, of: webView)
            if let self, self.tab === tab { self.tab = nil }
        }
        return .opened
    }

    /// 다른 페이지로 가면 작은 창도 닫힌다.
    func didLeavePage(of tab: Tab) {
        if self.tab === tab { self.tab = nil }
    }

    private func run(_ script: String, in frame: WKFrameInfo?, of webView: WKWebView) async -> Double {
        let result = try? await webView.callAsyncJavaScript(Self.find + script, in: frame, contentWorld: Self.world)
        return (result as? NSNumber)?.doubleValue ?? 0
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
        const wait = async (v, on) => {
            const end = performance.now() + 3000;
            while (performance.now() < end && (v.webkitPresentationMode === 'picture-in-picture') !== on) await new Promise(r => setTimeout(r, 50));
            return (v.webkitPresentationMode === 'picture-in-picture') === on ? 1 : 0;
        };

        """
    private static let measure = "return best ? best[0] : 0;"
    private static let open = "if (!best) return 0; best[1].webkitSetPresentationMode('picture-in-picture'); return await wait(best[1], true);"
    private static let untilClosed = """
        const shown = videos.find(v => v.webkitPresentationMode === 'picture-in-picture');
        if (shown) await new Promise(done => shown.addEventListener('webkitpresentationmodechanged', () => {
            if (shown.webkitPresentationMode !== 'picture-in-picture') done();
        }));
        return 1;
        """
    private static let close = """
        const shown = videos.find(v => v.webkitPresentationMode === 'picture-in-picture');
        if (!shown) return 0;
        shown.webkitSetPresentationMode('inline');
        return await wait(shown, false);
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
            let root: NSObject? = await withCheckedContinuation { done in
                let answer: @convention(block) (NSObject?) -> Void = { tree in
                    nonisolated(unsafe) let tree = tree
                    done.resume(returning: tree)
                }
                perform(Selector(("_frames:")), with: answer)
            }
            func flat(_ node: NSObject) -> [WKFrameInfo?] {
                let children = node.value(forKey: "childFrames") as? [NSObject] ?? []
                return [node.value(forKey: "info") as? WKFrameInfo] + children.flatMap(flat)
            }
            return root.map(flat) ?? [nil]
        }
    }
}
