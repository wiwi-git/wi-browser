import Foundation
import WiProtocol

/// 모든 도구 호출이 지나는 권한 검사. 0단계에는 주소 종류와 비밀번호 칸만 막는다.
/// 사이트별 권한과 승인은 3단계에서 여기에 넣는다.
enum PolicyGate {
    static func checkedURL(_ text: String?) throws -> URL {
        guard let text, let url = URL(string: text.contains("://") ? text : "https://" + text),
            let scheme = url.scheme?.lowercased(), url.host() != nil
        else { throw ToolError("bad_url", "주소를 이해하지 못했습니다.") }
        guard scheme == "http" || scheme == "https" else {
            throw ToolError("denied", "http와 https 주소만 열 수 있습니다.")
        }
        return url
    }

    static func checkTyping(secret: Bool) throws {
        if secret { throw ToolError("denied", "비밀번호와 카드 정보 칸은 사용자가 직접 입력해야 합니다. 사용자에게 알리세요.") }
    }
}
