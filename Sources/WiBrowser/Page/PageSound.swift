import Foundation
import WebKit

/// WebKit이 공개하지 않은 소리 상태. 없어지면 표시와 자막만 되지 않는다. 근거: ADR 0006.
extension WKWebView {
    private static let playing = "_isPlayingAudio", gpu = "_gpuProcessIdentifier"

    /// 웹의 소리를 내는 프로세스. 이 앱의 모든 탭이 함께 쓴다. 아직 없으면 nil이다.
    var soundProcess: pid_t? {
        guard responds(to: NSSelectorFromString(Self.gpu)), let pid = value(forKey: Self.gpu) as? pid_t, pid > 0 else { return nil }
        return pid
    }

    /// 소리가 나거나 그칠 때 부른다. 돌려준 것을 놓으면 그만둔다.
    func watchSound(_ changed: @escaping @MainActor (Bool) -> Void) -> AnyObject? {
        responds(to: NSSelectorFromString(Self.playing)) ? SoundWatch(self, Self.playing, changed) : nil
    }
}

@MainActor
private final class SoundWatch: NSObject {
    private let webView: WKWebView
    private let key: String
    private let changed: @MainActor (Bool) -> Void

    init(_ webView: WKWebView, _ key: String, _ changed: @escaping @MainActor (Bool) -> Void) {
        (self.webView, self.key, self.changed) = (webView, key, changed)
        super.init()
        webView.addObserver(self, forKeyPath: key, options: [], context: nil)
    }
    isolated deinit { webView.removeObserver(self, forKeyPath: key) }

    nonisolated override func observeValue(forKeyPath: String?, of: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        MainActor.assumeIsolated { changed(webView.value(forKey: key) as? Bool == true) }
    }
}
