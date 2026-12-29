import AppKit
import Foundation
import Testing
import WebKit
import WiProtocol

@testable import WiBrowser

/// 끌기와 마우스 올리기로 승인을 비켜 갈 수 없는지.
extension BrowserTests {
    /// 도구를 부르고, 물은 승인에는 모두 `answer`로 답한다.
    func callAnswering(
        _ answer: Approvals.Answer, _ router: ToolRouter, _ session: Session, _ tool: String, _ values: [String: any Sendable]
    ) async -> (asked: [String], text: String) {
        var asked: [String] = []
        let answering = Task { @MainActor in
            while !Task.isCancelled {
                if let request = agents.approvals.pending.first {
                    asked.append(request.title + "\n" + request.detail)
                    agents.approvals.answer(request.id, answer)
                }
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
        let response = await call(router, session, tool, values)
        answering.cancel()
        return (asked, response.text)
    }

    func script(_ session: Session, _ code: String) async throws -> String {
        "\(try await #require(session.currentTab).webView.callAsyncJavaScript(code, contentWorld: .page) ?? "nil")"
    }

    func center(_ session: Session, _ selector: String) async throws -> CGPoint {
        let code = "const b = document.querySelector('\(selector)').getBoundingClientRect(); return (b.x + b.width / 2) + ',' + (b.y + b.height / 2)"
        let parts = try await script(session, code).split(separator: ",").compactMap { Double($0) }
        return CGPoint(x: parts[0], y: parts[1])
    }

    func untilPressed(_ session: Session) async throws {
        for _ in 0..<300 {
            if try await script(session, "return window.pressed ? 1 : 0") == "1" { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("누르지 않았다")
    }

    @Test func 끌기로_버튼을_누를_수_없다() async throws {
        let session = trusted(7)
        let (router, page, _) = try await open("""
            <form method=post action=/x onsubmit="event.preventDefault(); o.textContent='제출됨'"><button style="width:200px">확인</button></form>
            <select id=s><option>하나<option>둘</select><p id=o>없음</p>
            """, session)
        let submit = try ref(page, "확인")
        let same = await callAnswering(.allow, router, session, "drag", ["ref": submit, "to_ref": submit])
        #expect(same.text.contains("bad_arguments"), "\(same.text)")
        // 같은 버튼 안에서 끌면 클릭이 되므로 클릭과 똑같이 묻는다.
        let at = try await center(session, "button")
        let inside = await callAnswering(
            .deny, router, session, "drag", ["ref": submit, "to_x": Double(at.x) + 60, "to_y": Double(at.y)])
        #expect(inside.asked.count == 1 && inside.asked[0].contains("양식 제출"), "\(inside.asked)")
        #expect(try await script(session, "return o.textContent") == "없음")
        // 누르면 맥의 메뉴가 떠서 앱이 멈춘다.
        let menu = await callAnswering(.allow, router, session, "drag", ["ref": try ref(page, "하나"), "to_ref": submit])
        #expect(menu.text.contains("use_select"), "\(menu.text)")
    }

    @Test func 끌기를_멈추면_누른_것이_되지_않는다() async throws {
        let html = """
            <button onclick="o.textContent='눌림'">시작</button><div role=button draggable=true id=card>카드</div>
            <div style="height:150px"></div><button>먼 곳</button><p id=o>없음</p>
            <script>addEventListener('mousedown', () => window.pressed = true, true);
            card.ondragstart = e => e.dataTransfer.setData('text/plain', 'x'); document.ondragend = () => o.textContent = '끌기 끝'; </script>
            """
        for (name, result) in [("시작", "없음"), ("카드", "끌기 끝")] {
            let session = trusted(7)
            let (router, page, _) = try await open(html, session)
            let values = ["ref": try ref(page, name), "to_ref": try ref(page, "먼 곳")]
            async let response = call(router, session, "drag", values)
            try await untilPressed(session)
            agents.pause(session, "시험")
            #expect(await response.text.contains("paused"))
            // 멈춘 뒤 늦게 시작된 끌기는 사용자의 마우스에 붙지 않고 끝난다.
            for _ in 0..<20 where try await script(session, "return o.textContent") != result {
                try await Task.sleep(for: .milliseconds(100))
            }
            #expect(try await script(session, "return o.textContent") == result, "\(name)")
            // 단추가 눌린 채로 남지 않아 다음 클릭이 된다.
            session.resume()
            _ = await call(router, session, "click", ["ref": try ref(page, "시작")])
            #expect(try await script(session, "return o.textContent") == "눌림", "\(name) 뒤의 클릭")
        }
    }

    @Test func 휴지통에_놓을_때는_무엇을_지우는지_묻는다() async throws {
        let session = trusted(7)
        let (router, page, _) = try await open("""
            <style>.c,section{width:200px;height:40px;background:#ddd;margin:4px}</style>
            <div id=list><div class=c draggable=true role=button id=A>메일A</div><div class=c draggable=true role=button id=B>메일B</div></div>
            <section class=mailTrash id=t1>🗑</section><section id=t2>여기에 놓아 삭제</section><section id=t3>보관함</section><p id=o>없음</p>
            <script>document.querySelectorAll('.c').forEach(c => c.ondragstart = e => e.dataTransfer.setData('text/plain', c.id));
            document.querySelectorAll('section').forEach(s => { s.ondragover = e => e.preventDefault();
              s.ondrop = e => { e.preventDefault(); o.textContent = s.id + e.dataTransfer.getData('text/plain'); }; });</script>
            """, session)
        func drag(to selector: String, _ answer: Approvals.Answer) async throws -> (asked: [String], text: String) {
            _ = await call(router, session, "screenshot")
            let end = try await center(session, selector)
            return await callAnswering(answer, router, session, "drag", ["ref": try ref(page, "메일A"), "to_x": Double(end.x), "to_y": Double(end.y)])
        }
        for place in ["#t1", "#t2"] {
            let denied = try await drag(to: place, .deny)
            #expect(denied.asked.count == 1 && denied.asked[0].contains("삭제") && denied.asked[0].contains("메일A"), "\(denied.asked)")
        }
        #expect(try await script(session, "return o.textContent") == "없음")
        #expect(try await drag(to: "#t3", .deny).asked.isEmpty)
        #expect(try await script(session, "return o.textContent") == "t3A")
        #expect(try await drag(to: "#t1", .allow).asked.count == 1)
        #expect(try await script(session, "return o.textContent") == "t1A")

        // 기다리는 동안 목록이 밀려 다른 것이 잡히면 놓지 않는다.
        _ = await call(router, session, "screenshot")
        let start = try await center(session, "#A"), end = try await center(session, "#t1"), tab = try #require(session.currentTab)
        let swapped = try await call(router, session, "drag", answering: .allow, before: {
            _ = try await tab.webView.evaluateJavaScript("list.prepend(document.getElementById('B')); o.textContent = '없음'; 1")
        }, ["x": Double(start.x), "y": Double(start.y), "to_x": Double(end.x), "to_y": Double(end.y)])
        #expect(swapped.response.text.contains("stale_ref"), "\(swapped.response.text)")
        #expect(try await script(session, "return o.textContent") == "없음")
    }

    @Test func 마우스를_올려_나타난_버튼도_묻는다() async throws {
        let session = trusted(7)
        let (router, page, _) = try await open("""
            <style>#card{width:300px;height:80px;background:#ddd;position:relative} #del{display:none;position:absolute;inset:0} #card:hover #del{display:block}</style>
            <div id=card role=button>상품 카드<button id=del onclick="event.stopPropagation(); o.textContent='지워짐'">삭제</button></div><p id=o>없음</p>
            <p id=balance>잔액 1,234,567원</p>
            """, session)
        let card = try ref(page, "상품 카드")
        let denied = await callAnswering(.deny, router, session, "click", ["ref": card])
        #expect(denied.asked.count == 1 && denied.asked[0].contains("“삭제”"), "\(denied.asked)")
        #expect(try await script(session, "return o.textContent") == "없음")
        // 좌표로 눌러도 같다. 마우스는 먼저 다른 곳으로 옮긴다.
        _ = await call(router, session, "hover", ["ref": card])
        _ = await call(router, session, "screenshot")
        let balance = try await center(session, "#balance"), at = try await center(session, "#card")
        _ = await call(router, session, "click_at", ["x": 30.0, "y": Double(balance.y)])
        #expect(session.entries.last?.detail.contains("잔액") == false, "페이지의 글은 기록하지 않는다")
        let byPoint = await callAnswering(.allow, router, session, "click_at", ["x": Double(at.x), "y": Double(at.y)])
        #expect(byPoint.asked.count == 1, "\(byPoint.asked)")
        #expect(try await script(session, "return o.textContent") == "지워짐")
    }
}
