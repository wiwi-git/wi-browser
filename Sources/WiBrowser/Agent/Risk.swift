import Foundation

/// 되돌리기 어렵거나 밖으로 나가는 동작. 놓칠 수 있으므로 유일한 방어로 쓰지 않는다.
enum Risk: String {
    case pay = "결제나 주문"
    case send = "전송이나 게시"
    case delete = "삭제나 해지"
    case consent = "동의나 권한 변경"
    case submit = "양식 제출"

    private static let words: [(Risk, String, String)] = [
        (.delete, "삭제|탈퇴|해지|제거|지우기|비우기|초기화|폐기",
         "delete|remove|erase|discard|deactivate|unsubscribe|reset|destroy|trash"),
        (.pay, "결제|구매|주문|송금|이체|구독|입금|출금|충전|후원|기부|예약|예매",
         "pay|payment|buy|purchase|order|checkout|check out|subscribe|donate|transfer|book now|withdraw"),
        (.send, "보내기|전송|발송|게시|발행|등록|댓글|답글|답장|공유|올리기",
         "send|post|publish|submit|reply|comment|share|tweet"),
        (.consent, "동의|허용|승인|수락|권한|초대|위임", "authorize|approve|allow|accept|grant|agree|invite|revoke"),
    ]
    /// 보기만 하는 버튼의 끝말. 예: 주문 내역, 댓글 보기.
    private static let harmless = "(내역|안내|보기|목록|조회|방법|후기|가이드|정보|검색)$|^(view|show|see|about|how to)\\b"

    private static func has(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// `whole`이면 글 전체가 동작 이름일 때만 고른다. 기사 제목 같은 링크를 거른다.
    static func of(text: String, whole: Bool) -> Risk? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if has(harmless, text) { return nil }
        return words.first { _, korean, english in
            whole
                ? has("^(\\S{1,6} ?)?(\(korean))(하기)?$|^(\(english))( now| all| account| order| message)?$", text)
                : has("(\(korean))|\\b(\(english))\\b", text)
        }?.0
    }

    /// 주소만 열어도 실행되는 동작. 경로 조각이나 값이 동작 이름과 똑같을 때만 고른다.
    static func of(url: URL) -> Risk? {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let parts = url.pathComponents + query.flatMap { [$0.name, $0.value ?? ""] }
        return words.first { _, _, english in parts.contains { has("^(\(english))$", $0) } }?.0
    }

    /// 요소에 하려는 일.
    enum Act {
        case click, key(String)
        /// 마우스 올리기와 오른쪽 클릭. 그것만으로 실행되는 일은 없다고 본다.
        case point
        /// 끌 것과 놓을 곳, 두 요소에 하는 일이다.
        case drag
    }

    static func of(_ intent: Intent, _ act: Act = .click) -> Risk? { of([intent], act) }

    static func of(_ targets: [Intent], _ act: Act) -> Risk? {
        guard let first = targets.first, let last = targets.last else { return nil }
        return switch act {
        case .click: click(first)
        case .key(let key): press(key.lowercased(), on: first)
        case .point: nil
        // 끌려면 먼저 눌러야 하고, 같은 버튼 안에서 놓으면 클릭이 된다.
        case .drag: drop(last) ?? click(first)
        }
    }

    private static func press(_ key: String, on intent: Intent) -> Risk? {
        let combined = key.hasPrefix("cmd+") || key.hasPrefix("ctrl+") || key.hasPrefix("meta+") || key.hasPrefix("control+")
        switch key.split(separator: "+").last {
        case "enter":
            guard intent.editable else { return click(intent) }
            if intent.search { return nil }
            // 채팅처럼 Enter로 보내는 편집기가 많다.
            if intent.multiline || combined { return .send }
            if let form = intent.form { return submitting(form) }
            return of(text: intent.name, whole: false) ?? (has("메시지|채팅|message|chat", intent.name) ? .send : nil)
        case "space": return intent.editable ? nil : click(intent)
        case "delete", "backspace": return intent.editable ? nil : .delete
        default: return nil
        }
    }

    private static func click(_ intent: Intent) -> Risk? {
        if intent.editable || intent.tag == "select" { return nil }
        if intent.role == "링크", let url = URL(string: intent.href), ["http", "https"].contains(url.scheme) {
            return of(url: url) ?? of(text: intent.name, whole: true)
        }
        if ["버튼", "클릭", "메뉴", "항목", "링크", "스위치"].contains(intent.role),
            let risk = of(text: intent.name.isEmpty ? intent.hint : intent.name, whole: false)
        {
            // 검색창 옆의 버튼은 이름에 다른 말이 있어도 검색이다.
            if !(intent.submit && intent.form?.search == true) { return risk }
        }
        if intent.submit, let form = intent.form { return submitting(form) }
        return nil
    }

    /// 놓는 곳에는 내용이 함께 들어 있으므로 이름 전체가 동작일 때만 고른다.
    private static func drop(_ intent: Intent) -> Risk? {
        intent.trash ? .delete : of(text: intent.name, whole: true)
    }

    private static func submitting(_ form: Intent.Form) -> Risk? {
        if form.search { return nil }
        return of(text: form.label, whole: false) ?? (form.long ? .send : form.post ? .submit : nil)
    }
}
