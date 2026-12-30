import AppKit
import SwiftUI

/// 실시간 자막. 밝은 영상 위에서도 읽히도록 검은 바탕에 흰 글자로 보인다.
struct CaptionBar: View {
    let captions: LiveCaptions

    var body: some View {
        if captions.state != .off {
            VStack(alignment: .leading, spacing: 10) {
                if let noise = captions.noise { Text("[\(noise)]").font(.system(size: captions.settings.size * 0.75, weight: .semibold)).foregroundStyle(.yellow) }
                content
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) { note; Spacer(); controls }
                    VStack(alignment: .leading, spacing: 8) { note; controls }
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 12).frame(maxWidth: 760, alignment: .leading)
            .background(.black.opacity(0.88), in: .rect(cornerRadius: 14))
            .foregroundStyle(.white).environment(\.colorScheme, .dark)
            .padding(.horizontal, 18).padding(.bottom, 18)
            .accessibilityElement(children: .contain).accessibilityLabel("실시간 자막")
        }
    }

    @ViewBuilder private var content: some View {
        switch captions.state {
        case .off: EmptyView()
        case .needsDownload:
            Text("\(captions.settings.language.label) 자막을 만들려면 애플의 음성 자료를 한 번 내려받아야 합니다.")
            Button("내려받기") { captions.download() }.buttonStyle(.borderedProminent)
        case .downloading:
            HStack(spacing: 10) { ProgressView().controlSize(.small); Text("\(captions.settings.language.label) 음성 자료를 내려받는 중…") }
        case .failed(let reason):
            Text(reason).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("다시 켜기") { captions.start() }
                settingsButton
            }
        case .on:
            if captions.isDeaf {
                Text("소리가 들어오지 않습니다. 영상이 조용한 것일 수 있습니다. 계속 그러면 시스템 설정의 “화면 및 시스템 오디오 녹음”에서 wi browser를 켜고 자막을 다시 켜 주세요.")
                    .fixedSize(horizontal: false, vertical: true)
                settingsButton
            } else if captions.shown.isEmpty, captions.isIdle {
                Text("소리 나는 영상이 없습니다. 영상이 음소거되어 있으면 자막이 나오지 않으니 음소거를 풀어 주세요.").fixedSize(horizontal: false, vertical: true)
            } else if captions.shown.isEmpty, captions.noise == nil {
                Text("소리를 기다리는 중…").foregroundStyle(.secondary)
            }
            if !captions.shown.isEmpty {
                Text(captions.shown).font(.system(size: captions.settings.size, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var settingsButton: some View {
        Button("시스템 설정 열기") {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!)
        }
    }
    private var note: some View { Text("이 맥 안에서 만듭니다. 틀릴 수 있습니다.").font(.caption).foregroundStyle(.secondary).fixedSize() }
    private var controls: some View {
        HStack(spacing: 14) {
            Picker("말", selection: Binding(get: { captions.settings.language }, set: captions.choose)) {
                ForEach(LiveCaptions.Language.allCases) { Text($0.label).tag($0) }
            }.labelsHidden().fixedSize().accessibilityLabel("영상에서 쓰는 말")
            IconButton("textformat.size.smaller", "자막 작게", isEnabled: captions.canResize(-1)) { captions.resize(-1) }
            IconButton("textformat.size.larger", "자막 크게", isEnabled: captions.canResize(1)) { captions.resize(1) }
            IconButton("xmark", "자막 끄기 (⇧⌘K)") { captions.stop() }
        }
    }
}
