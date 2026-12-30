import Foundation

/// 하지 못한 이유. 같은 이유가 다시 생겨도 새 알림으로 본다.
struct Notice: Equatable, Identifiable {
    let id = UUID()
    let text: String
    init(_ text: String) { self.text = text }

    /// 글이 길수록 오래 보인다. 천천히 읽는 사람도 다 읽을 수 있어야 한다.
    var duration: Duration { .seconds(max(8, Double(text.count) / 4)) }
}
