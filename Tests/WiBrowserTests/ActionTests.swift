import AppKit
import Foundation
import Testing
import WebKit
import WiProtocol

@testable import WiBrowser

/// 5단계에서 더한 AI 조작.
extension BrowserTests {
    @Test func AI가_뒤로_가고_보낸_양식은_다시_보내지_않는다() async throws {
        let server = try await TestServer([
            "/": (html, "<title>하나</title><h1>첫 글</h1><a href='/two'>다음</a>"),
            "/two": (html, "<title>둘</title><h1>둘째 글</h1><form method=post action='/order'><button>확인</button></form>"),
            "/order": (html, "<title>셋</title><h1>주문 완료</h1>"),
        ])
        let router = ToolRouter(agents: agents), session = trusted(7)
        let nothing = await call(router, session, "navigate", ["url": server.url("/").absoluteString])
        #expect(nothing.text.contains("첫 글"))
        #expect(await call(router, session, "go", ["action": "back"]).text.contains("no_history"))
        _ = await call(router, session, "click", ["ref": try ref(nothing.text, "다음")])
        let back = await call(router, session, "go", ["action": "back"])
        #expect(back.text.contains("첫 글"), "\(back.text)")
        // 되살아난 문서에서도 새로 받은 번호로 누를 수 있어야 한다.
        let next = await call(router, session, "click", ["ref": try ref(back.text, "다음")])
        #expect(next.text.contains("둘째 글"), "\(next.text)")
        let sent = try await call(router, session, "click", answering: .allow, ["ref": try ref(next.text, "확인")])
        #expect(sent.response.text.contains("주문 완료"))
        // 주문 주소라 먼저 사용자에게 묻고, 허용해도 양식은 다시 보내지 않는다.
        let again = try await call(router, session, "go", answering: .allow, ["action": "reload"]).response
        #expect(again.text.contains("다시 보내게") && again.text.contains("주문 완료"), "\(again.text)")
        let away = await call(router, session, "go", ["action": "back"])
        #expect(away.text.contains("둘째 글"), "\(away.text)")
        let forward = try await call(router, session, "go", answering: .allow, ["action": "forward"]).response
        #expect(forward.text.contains("다시 보내게"), "\(forward.text)")
    }
}
