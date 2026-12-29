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

    @Test func 마우스를_올려야_열리는_메뉴를_쓴다() async throws {
        let session = trusted(7)
        let (router, page, _) = try await open("""
            <style>ul{display:none} nav:hover ul{display:block}</style>
            <nav style="width:200px"><a href="#top">제품</a><ul><li><a href="#key" onclick="document.title='골랐다'">키보드</a></ul></nav>
            <button onmouseover="this.nextSibling.textContent='설명 글 '+event.isTrusted">삭제</button><p></p>
            """, session)
        #expect(!page.contains("키보드"))
        let menu = await call(router, session, "hover", ["ref": try ref(page, "제품")])
        #expect(menu.text.contains("키보드"), "\(menu.text)")
        _ = await call(router, session, "click", ["ref": try ref(menu.text, "키보드")])
        await eventually("메뉴 항목이 눌린다") { session.currentTab?.title == "골랐다" }
        // 올리기만 하는 것은 삭제가 아니므로 묻지 않는다.
        let tip = await call(router, session, "hover", ["ref": try ref(page, "삭제")])
        #expect(tip.text.contains("설명 글 true") && agents.approvals.pending.isEmpty, "\(tip.text)")
    }
}
