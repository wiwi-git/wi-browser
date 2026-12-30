import AppKit
import SwiftUI

/// 다른 앱의 링크를 이 앱이 여는지 보고, 그렇게 바꾼다. 바꿀 때는 맥이 사용자에게 확인을 받는다.
@MainActor @Observable
final class DefaultBrowser {
    enum Outcome { case done, refused, partly }

    private(set) var isDefault = true
    private(set) var isAsking = false
    /// 개발용 앱은 링크를 받는다고 적어 두지 않아 바꿀 수 없다.
    let isSupported: Bool
    /// 안내를 닫으면 다시 보이지 않는다. 메뉴에서는 언제든 바꿀 수 있다.
    private(set) var isHintHidden: Bool
    @ObservationIgnored private let opens: (String) -> Bool
    @ObservationIgnored private let change: (String) async throws -> Void
    @ObservationIgnored private let defaults: UserDefaults
    private static let hiddenKey = "hidesDefaultBrowserHint"

    init(
        isSupported: Bool = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") != nil, defaults: UserDefaults = .standard,
        opens: @escaping (String) -> Bool = {
            NSWorkspace.shared.urlForApplication(toOpen: URL(string: "\($0)://example.com")!)?.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL
        },
        change: @escaping (String) async throws -> Void = {
            try await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: $0)
        }
    ) {
        (self.isSupported, self.defaults, self.opens, self.change) = (isSupported, defaults, opens, change)
        isHintHidden = defaults.bool(forKey: Self.hiddenKey)
        refresh()
    }

    var showsHint: Bool { isSupported && !isDefault && !isHintHidden }

    func refresh() { isDefault = opens("http") && opens("https") }
    func hideHint() {
        isHintHidden = true
        defaults.set(true, forKey: Self.hiddenKey)
    }

    func become() async -> Outcome {
        isAsking = true
        defer {
            isAsking = false
            refresh()
        }
        // http를 바꾸면 맥이 https도 함께 바꾼다. 그대로 남았을 때만 따로 바꿔, 확인창이 두 번 뜨지 않게 한다.
        for scheme in ["http", "https"] where !opens(scheme) {
            do { try await change(scheme) } catch { break }
            for _ in 0..<10 where !(opens("http") && opens("https")) { try? await Task.sleep(for: .milliseconds(100)) }
            // 오류 없이 그대로면 거절한 것으로 본다. 이어서 또 묻지 않는다.
            if !opens(scheme) { break }
        }
        return switch (opens("http"), opens("https")) {
        case (true, true): .done
        case (false, false): .refused
        default: .partly
        }
    }
}

/// 새 탭 위의 안내.
struct DefaultBrowserHint: View {
    let browser: BrowserWindow
    private var state: DefaultBrowser { browser.defaultBrowser }
    private var message: some View { Text("다른 앱의 링크를 wi browser에서 열까요?").font(.callout) }
    private var button: some View {
        Button("기본 브라우저로 설정") { browser.becomeDefault() }
            .controlSize(.small).buttonStyle(.borderedProminent).fixedSize().disabled(state.isAsking)
    }

    var body: some View {
        if state.showsHint {
            HStack(alignment: .top, spacing: 12) {
                // 나눈 화면처럼 좁으면 위아래로 놓는다.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { message.lineLimit(1).fixedSize(); button }
                    VStack(alignment: .leading, spacing: 8) { message; button }
                }
                IconButton("xmark", "이 안내 그만 보기") { state.hideHint() }
            }
            .padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 6)
            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 10))
            .padding(.top, 14)
        }
    }
}
