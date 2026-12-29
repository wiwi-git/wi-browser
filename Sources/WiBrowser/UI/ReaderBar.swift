import SwiftUI

/// 본문을 크게 보는 동안 페이지 아래에 뜨는 조작 막대.
struct ReaderBar: View {
    let browser: BrowserWindow
    private var reader: Reader { browser.store.reader }

    var body: some View {
        if browser.store.selected?.readerURL != nil {
            HStack(spacing: 14) {
                button("textformat.size.smaller", "글자 작게 (⌘-)") { browser.zoomOut() }.disabled(!reader.canResize(-1))
                button("textformat.size.larger", "글자 크게 (⌘+)") { browser.zoomIn() }.disabled(!reader.canResize(1))
                Picker("색", selection: Binding(get: { reader.style.theme }, set: { browser.setReaderTheme($0) })) {
                    ForEach(Reader.Theme.allCases) { Text($0.label).tag($0) }
                }.labelsHidden().fixedSize().accessibilityLabel("바탕과 글자의 색")
                if browser.store.readAloud.state == .idle {
                    button("speaker.wave.2", "본문 소리로 읽기 (⇧⌘R)") { browser.readAloud() }
                }
                button("xmark", "원래 페이지로 (⇧⌘B)") { browser.toggleReader() }
            }
            .modifier(FloatingBar())
        } else if let problem = reader.problem {
            ProblemBar(text: problem, dismiss: reader.dismissProblem)
        }
    }

    private func button(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.title3).frame(width: 26, height: 26) }
            .buttonStyle(.borderless).accessibilityLabel(label.withoutKeys).hint(label)
    }
}
