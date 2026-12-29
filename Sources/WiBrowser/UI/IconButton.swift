import SwiftUI

/// 그림만 있는 버튼. 힌트와 VoiceOver 이름을 함께 단다.
struct IconButton: View {
    let icon: String
    let label: String
    var size = 20.0
    var isEnabled = true
    let action: () -> Void

    init(_ icon: String, _ label: String, size: Double = 20, isEnabled: Bool = true, _ action: @escaping () -> Void) {
        (self.icon, self.label, self.size, self.isEnabled, self.action) = (icon, label, size, isEnabled, action)
    }

    var body: some View {
        Button(action: action) { Image(systemName: icon).font(size > 20 ? .title3 : .body).frame(width: size, height: size) }
            .buttonStyle(.borderless).accessibilityLabel(label.withoutKeys)
            // 누를 수 없을 때도 힌트가 뜨도록 힌트를 바깥에 둔다.
            .disabled(!isEnabled).hint(label)
    }
}

extension String {
    /// 힌트에서 "(⌘R)" 같은 단축키를 뺀 이름. VoiceOver는 기호를 하나씩 읽는다.
    var withoutKeys: String { replacing(/\ \([^)]*\)$/, with: "") }
}
