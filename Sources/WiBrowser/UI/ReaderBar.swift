import SwiftUI

/// 본문을 크게 보는 동안 페이지 아래에 뜨는 조작 막대.
struct ReaderBar: View {
    let browser: BrowserWindow
    private var reader: Reader { browser.store.reader }

    var body: some View {
        if let tab = browser.store.selected, tab.showsReader {
            BarRows {
                IconButton("textformat.size.smaller", "글자 작게 (⌘-)", size: 26, isEnabled: reader.canResize(-1)) { browser.zoomOut() }
                IconButton("textformat.size.larger", "글자 크게 (⌘+)", size: 26, isEnabled: reader.canResize(1)) { browser.zoomIn() }
                if !browser.store.readAloud.isOn(tab) {
                    IconButton("speaker.wave.2", "본문 소리로 읽기 (⇧⌘R)", size: 26) { browser.readAloud() }
                }
                IconButton("xmark", "원래 페이지로 (⇧⌘B)", size: 26) { browser.toggleReader() }
            } choices: {
                Picker("색", selection: Binding(get: { reader.style.theme }, set: { browser.setReaderTheme($0) })) {
                    ForEach(Reader.Theme.allCases) { Text($0.label).tag($0) }
                }.labelsHidden().fixedSize().accessibilityLabel("바탕과 글자의 색")
            }
        } else if let problem = reader.problem {
            NoticeBar(notice: problem, dismiss: reader.dismissProblem)
        }
    }
}
