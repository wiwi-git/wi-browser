import Foundation
import Observation
import WiProtocol

/// 본문만 큰 글자와 뚜렷한 색으로 보는 화면. 크기와 색은 모든 탭이 함께 쓰고 다음에도 이어진다.
@MainActor @Observable
final class Reader {
    enum Theme: String, Codable, CaseIterable, Identifiable {
        case whiteOnBlack, yellowOnBlack, blackOnWhite, blackOnCream
        var id: Self { self }
        var label: String {
            switch self {
            case .whiteOnBlack: "검은 바탕에 흰 글자"
            case .yellowOnBlack: "검은 바탕에 노란 글자"
            case .blackOnWhite: "흰 바탕에 검은 글자"
            case .blackOnCream: "크림색 바탕에 검은 글자"
            }
        }
        var colors: (back: String, text: String, link: String) {
            switch self {
            case .whiteOnBlack: ("#000000", "#ffffff", "#8fd3ff")
            case .yellowOnBlack: ("#000000", "#ffff00", "#7df9ff")
            case .blackOnWhite: ("#ffffff", "#000000", "#0000c8")
            case .blackOnCream: ("#fbf1d9", "#000000", "#0b3d91")
            }
        }
    }
    struct Style: Codable, Equatable {
        var size = 28.0
        var theme = Theme.whiteOnBlack
    }

    static let sizes = [20.0, 24, 28, 34, 40, 48, 58, 70]
    private(set) var style: Style
    private(set) var isUnsaved = false
    /// 열지 못한 이유.
    private(set) var problem: Notice?
    /// 여는 중인 탭과 그 차례.
    @ObservationIgnored private var opening: [Int: Int] = [:]
    @ObservationIgnored private var turn = 0
    @ObservationIgnored private let file: PrivateFile<Style>

    init(paths: AppPaths) {
        file = PrivateFile(path: paths.reader, paths: paths)
        style = file.read() ?? Style()
    }

    func open(_ tab: Tab) async {
        problem = nil
        // AI가 쓰는 탭을 덮으면 AI가 페이지 대신 이 화면을 누른다.
        guard tab.rules.belongsToUser else { return problem = Notice("AI가 쓰는 탭에서는 켤 수 없습니다.") }
        guard !tab.isBlank, tab.loadError == nil, !tab.page.isUnsafe, let url = tab.webView.url else { return problem = Notice("크게 볼 페이지가 없습니다.") }
        turn += 1
        let mine = turn
        opening[tab.id] = mine
        let isOpen = await ReaderScript.open(look, in: tab.webView)
        // 여는 사이에 껐다. 다시 켰으면 그쪽이 맡는다.
        guard opening[tab.id] == mine else { return }
        opening[tab.id] = nil
        guard isOpen else { return problem = Notice("이 페이지에서 본문을 찾지 못했습니다. 대신 ⌘+로 확대해 보세요.") }
        // 만드는 사이에 다른 문서로 갔으면 덮은 것도 함께 사라졌다.
        guard tab.webView.url == url else { return close(tab) }
        tab.readerURL = url
        ReaderScript.whenRemoved(from: tab.webView) { [weak self, weak tab] in
            tab?.readerURL = nil
            self?.problem = Notice("이 사이트가 화면을 거듭 다시 그려 크게 볼 수 없습니다. 대신 ⌘+로 확대해 보세요.")
        }
    }

    func isOn(_ tab: Tab) -> Bool { tab.readerURL != nil || opening[tab.id] != nil }

    func close(_ tab: Tab) {
        opening[tab.id] = nil
        tab.readerURL = nil
        ReaderScript.close(in: tab.webView)
    }

    /// 문서를 새로 열지 않고 주소만 바꾸는 사이트에서 앞의 글이 남지 않게 한다.
    func follow(_ tab: Tab) {
        if let shown = tab.readerURL, Self.document(shown) != Self.document(tab.webView.url) { close(tab) }
    }

    /// `#` 뒤는 같은 글 안의 자리다. 다만 `#/`와 `#!`는 화면을 가리키는 데 쓰는 사이트가 있다.
    private static func document(_ url: URL?) -> String? {
        guard let url else { return nil }
        let fragment = url.fragment() ?? ""
        return fragment.hasPrefix("/") || fragment.hasPrefix("!") ? url.absoluteString : String(url.absoluteString.prefix { $0 != "#" })
    }

    func canResize(_ step: Int) -> Bool { Self.sizes.indices.contains(index + step) }
    func resize(_ step: Int, in tabs: [Tab]) {
        if canResize(step) { change(Style(size: Self.sizes[index + step], theme: style.theme), in: tabs) }
    }
    func change(_ new: Style, in tabs: [Tab]) {
        style = new
        isUnsaved = !file.write(new)
        refresh(tabs)
    }
    /// 글자 크기는 페이지의 배율을 빼고 정하므로 배율이 바뀌면 다시 맞춘다.
    func refresh(_ tabs: [Tab]) {
        for tab in tabs where tab.readerURL != nil { ReaderScript.apply(look, in: tab.webView) }
    }
    func dismissProblem() { problem = nil }

    private var index: Int { Self.sizes.lastIndex { $0 <= style.size } ?? 0 }
    private var look: ReaderScript.Look {
        let colors = style.theme.colors
        return .init(size: style.size, back: colors.back, text: colors.text, link: colors.link)
    }
}
