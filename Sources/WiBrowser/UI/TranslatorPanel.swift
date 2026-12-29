import SwiftUI

struct TranslatorPanel: View {
    let browser: BrowserWindow
    private var translator: Translator { browser.translator }

    private var notice: String? {
        translator.loadError.map { "번역을 열지 못했습니다. \($0)" } ?? (translator.isCut ? "글이 길어 앞부분만 넣었습니다." : nil)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("구글 번역").font(.headline)
                Spacer()
                Button("새 탭에서 열기", systemImage: "arrow.up.right.square") { browser.openTranslatorInTab() }.hint("새 탭에서 열기 (글은 옮기지 않음)")
                Button("닫기", systemImage: "xmark") { browser.toggleTranslator() }.hint("번역 닫기 (⇧⌘L)")
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless).padding(.horizontal, 14).frame(height: 44)
            Divider()
            if translator.isCut {
                Text("글이 길어 앞부분만 넣었습니다.").font(.caption).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 6)
            }
            WebArea(view: translator.webView).overlay {
                if let error = translator.loadError {
                    VStack(spacing: 12) {
                        Text("번역을 열지 못했습니다").font(.headline)
                        Text(error).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button("다시 시도") { translator.retry() }
                    }
                    .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .windowBackgroundColor))
                }
            }
            Divider()
            Text("여기에 넣은 글은 구글로 보내집니다.").font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).frame(height: 26)
        }
        .onChange(of: notice, initial: true) { if let notice { Announcer.say(notice) } }
    }
}
