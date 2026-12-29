/// 누르거나 키를 보낼 요소가 무엇인지. 격리된 월드의 스크립트가 알려준다.
struct Intent: Decodable, Equatable {
    struct Form: Decodable, Equatable {
        var post = false
        var search = false
        /// 여러 줄 글을 쓰는 칸이 있다.
        var long = false
        /// 기본 제출 버튼의 이름.
        var label = ""
    }
    var tag = ""
    var type = ""
    var role = ""
    var name = ""
    /// 이름이 없는 아이콘 버튼의 id와 class.
    var hint = ""
    /// 놓으면 지워지는 자리로 보인다.
    var trash = false
    var href = ""
    var submit = false
    var editable = false
    var multiline = false
    var search = false
    var form: Form?
    /// 함께 보내질 내용. 비밀번호와 카드 칸은 뺀다.
    var fields: [String] = []
    /// 요소가 든 문서의 도메인. 앱이 채운다.
    var host: String?
    /// 요소의 신원. 이름이 같은 다른 버튼이나 다른 문서를 가려낸다.
    var document = ""
    var number = 0
    /// 끄는 동안 그 자리에 겹쳐 있는 다른 요소들의 번호.
    var under: [Int] = []

    /// 같은 요소이고 내용도 같은지. 마우스를 올리면 바뀌곤 하는 class는 보지 않으므로, 위험은 따로 비교해야 한다.
    func isSame(as other: Intent) -> Bool {
        var copy = self
        copy.hint = other.hint
        copy.under = other.under
        return copy == other
    }
}
