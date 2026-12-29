import SwiftUI

/// 본문을 크게 보는 동안 페이지 아래에 뜨는 조작 막대.
struct ReaderBar: View {
    let browser: BrowserWindow
    private var reader: Reader { browser.store.reader }

    var body: some View {
        if browser.store.selected?.showsReader == true {
            HStack(spacing: 14) {
                IconButton("textformat.size.smaller", "글자 작게 (⌘-)", size: 26, isEnabled: reader.canResize(-1)) { browser.zoomOut() }
                IconButton("textformat.size.larger", "글자 크게 (⌘+)", size: 26, isEnabled: reader.canResize(1)) { browser.zoomIn() }
                Picker("색", selection: Binding(get: { reader.style.theme }, set: { browser.setReaderTheme($0) })) {
                    ForEach(Reader.Theme.allCases) { Text($0.label).tag($0) }
                }.labelsHidden().fixedSize().accessibilityLabel("바탕과 글자의 색")
                if browser.store.readAloud.state == .idle {
                    IconButton("speaker.wave.2", "본문 소리로 읽기 (⇧⌘R)", size: 26) { browser.readAloud() }
                }
                IconButton("xmark", "원래 페이지로 (⇧⌘B)", size: 26) { browser.toggleReader() }
            }
            .modifier(FloatingBar())
        } else if let problem = reader.problem {
            ProblemBar(text: Self.text(problem), dismiss: reader.dismissProblem)
        }
    }

    private static func text(_ problem: Reader.Problem) -> String {
        switch problem {
        case .notUserTab: "AI가 쓰는 탭에서는 켤 수 없습니다."
        case .noPage: "크게 볼 페이지가 없습니다."
        case .noArticle: "이 페이지에서 본문을 찾지 못했습니다. 대신 ⌘+로 확대해 보세요."
        }
    }
}
