import SwiftUI

/// 화면에 나타난 것을 VoiceOver로도 알린다. VoiceOver가 꺼져 있으면 아무 일도 없다.
@MainActor
enum Announcer {
    private(set) static var last = ""

    static func say(_ text: String) {
        last = text
        var message = AttributedString(text)
        // 읽던 것에 밀려 빠지지 않게 한다. 승인은 1분 안에 답해야 한다.
        message.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(message).post()
    }
}
