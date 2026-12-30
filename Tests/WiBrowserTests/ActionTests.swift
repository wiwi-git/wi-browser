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

    @Test func 끌어서_놓고_오른쪽_클릭한다() async throws {
        let session = trusted(7)
        let (router, page, _) = try await open("""
            <style>div[role=button],section{width:160px;height:40px;background:#ddd;margin:8px} section{height:70px}</style>
            <div role=button id=card draggable=true>카드</div>
            <section id=done aria-label=완료함><button>완료함 자리</button></section>
            <section id=trash><button>휴지통</button></section>
            <div role=button id=knob style="touch-action:none">손잡이</div><p id=o></p><p id=e></p>
            <script>
            addEventListener('click', e => document.title += '클릭 ' + e.target.nodeName);
            const say = t => o.textContent = t;
            card.ondragstart = e => e.dataTransfer.setData('text/plain', '카드값');
            card.ondragend = e => document.getElementById('e').textContent = '끝 ' + e.dataTransfer.dropEffect;
            for (const box of [done, trash]) {
              box.ondragover = e => e.preventDefault();
              box.ondrop = e => { e.preventDefault(); say(box.id + ' ' + e.dataTransfer.getData('text/plain') + ' ' + e.isTrusted); };
            }
            let from = null;
            knob.onpointerdown = e => { from = e.clientX; knob.setPointerCapture(e.pointerId); };
            knob.onpointermove = e => { if (from !== null) knob.style.marginLeft = 8 + e.clientX - from + 'px'; };
            knob.onpointerup = e => { say('옮김 ' + Math.round(e.clientX - from) + ' ' + e.isTrusted); from = null; };
            card.oncontextmenu = e => { e.preventDefault(); say('사이트 메뉴 ' + e.isTrusted); };
            knob.oncontextmenu = e => document.getElementById('e').textContent = '기본 메뉴';
            </script>
            """, session)
        let card = try ref(page, "카드"), knob = try ref(page, "손잡이")
        let dropped = await call(router, session, "drag", ["ref": card, "to_ref": try ref(page, "완료함 자리")])
        #expect(dropped.text.contains("done 카드값 true"), "\(dropped.text)")
        #expect(dropped.text.contains("끝 "), "dragend가 온다: \(dropped.text)")
        let selected = try await session.currentTab!.webView.callAsyncJavaScript("return getSelection().toString()", contentWorld: .page)
        #expect(selected as? String == "", "지나간 글자를 선택하지 않는다")
        #expect(session.currentTab?.title == "", "끌어 놓기는 클릭이 아니다: \(session.currentTab?.title ?? "")")
        let trashed = try await call(router, session, "drag", answering: .deny, ["ref": card, "to_ref": try ref(page, "휴지통")])
        #expect(trashed.title.contains("삭제") && trashed.response.text.contains("denied"))

        let spot = try await PageReader.locate(try #require(ElementRef(knob)), in: session.currentTab!.page).point
        let moved = await call(router, session, "drag", ["ref": knob, "to_x": Double(spot.x) + 90, "to_y": Double(spot.y)])
        #expect(moved.text.contains("옮김 90 true"), "\(moved.text)")

        let menu = await call(router, session, "click", ["ref": card, "button": "right"])
        #expect(menu.text.contains("사이트 메뉴 true"), "\(menu.text)")
        // 맥의 메뉴가 뜨면 여기서 멈춘다.
        let native = await call(router, session, "click", ["ref": knob, "button": "right"])
        #expect(native.text.contains("기본 메뉴"), "\(native.text)")
    }

    @Test func 폼의_여러_칸을_한_번에_채운다() async throws {
        let session = trusted(7)
        let (router, page, _) = try await open("""
            <form method=post action=/sent><label>이름 <input id=n></label><label>메모 <textarea id=m></textarea></label>
            <label>배송 <select id=s><option>일반<option>새벽</select></label>
            <label><input type=checkbox id=a> 선물 포장</label><label><input type=checkbox id=b checked> 문자 알림</label>
            <label><input type=radio name=r id=r1 checked> 카드</label><label><input type=radio name=r id=r2> 이체</label>
            <label>고정 <input readonly value=어제></label><label>비밀번호 <input type=password id=p></label><button>주문</button></form>
            """, session)
        func field(_ name: String, _ value: String) throws -> ToolArguments.Field { .init(ref: try ref(page, name), value: value) }
        let state = "return [n.value, m.value, s.value, a.checked, b.checked, r2.checked, p.value].join('|')"
        func now() async throws -> String {
            try await session.currentTab!.webView.callAsyncJavaScript(state, contentWorld: .page) as? String ?? ""
        }
        // 비밀번호가 섞이면 아무 칸도 바꾸지 않는다.
        let secret = await call(router, session, "fill_form", ["fields": [try field("이름", "홍길동"), try field("비밀번호", "x")]])
        #expect(secret.text.contains("denied"))
        #expect(try await now() == "||일반|false|true|false|")

        let filled = await call(router, session, "fill_form", ["fields": [
            try field("이름", "홍길동"), try field("메모", "문 앞 👍"), try field("배송", "새벽"), try field("선물 포장", "true"),
            try field("문자 알림", "false"), try field("이체", "true"),
        ]])
        #expect(try await now() == "홍길동|문 앞 👍|새벽|true|false|true|", "\(filled.text)")
        #expect(filled.text.contains("홍길동") && !filled.isError)
        #expect(session.entries.last?.detail == "6칸", "기록에 채운 글을 남기지 않는다")

        let stuck = await call(router, session, "fill_form", ["fields": [try field("이름", "김철수"), try field("배송", "없는 것")]])
        #expect(stuck.text.contains("no_option") && stuck.text.contains("아무 칸도"), "\(stuck.text)")
        let fixed = await call(router, session, "fill_form", ["fields": [try field("이름", "김철수"), try field("고정", "오늘")]])
        #expect(fixed.text.contains("not_editable"), "\(fixed.text)")
        let missing = await call(
            router, session, "fill_form", ["fields": [ToolArguments.Field(ref: try ref(page, "이름"), value: nil)]])
        #expect(missing.text.contains("bad_arguments") && missing.text.contains("value가 없습니다"), "\(missing.text)")
        #expect(try await now().hasPrefix("홍길동|"), "문제가 있으면 하나도 바꾸지 않는다")
        let typed = await call(router, session, "type", ["ref": try ref(page, "고정"), "text": "오늘"])
        #expect(typed.text.contains("not_editable"), "\(typed.text)")
    }

    @Test func 정규식으로_필요한_줄만_찾는다() async throws {
        let session = trusted(7)
        let filler = (0..<300).map { "<p>문단 \($0)</p>" }.joined()
        let long = String(repeating: "가나다 ", count: 200)
        let (router, _, _) = try await open("""
            \(filler)<p>총액: 12,300원</p><button onclick="document.title='눌림'">결과 보기</button>
            <p>\(long)바늘\(long)</p><p>\(String(repeating: "a", count: 60))!</p>
            """, session)
        let price = await call(router, session, "find", ["pattern": "총액.*[0-9,]+원|결과 보기"])
        #expect(price.text.contains("2줄") && price.text.contains("12,300원") && !price.text.contains("문단"), "\(price.text)")
        _ = await call(router, session, "click", ["ref": try ref(price.text, "결과 보기")])
        await eventually("찾은 번호로 누른다") { session.currentTab?.title == "눌림" }
        let needle = await call(router, session, "find", ["pattern": "바늘"])
        #expect(needle.text.contains("바늘") && needle.text.count < 600)
        #expect(await call(router, session, "find", ["pattern": "없는 글"]).text.contains("찾은 곳 없음"))
        #expect(await call(router, session, "find", ["pattern": "("]).text.contains("bad_arguments"))
        // 앱이 붙인 번호와 역할은 찾지 않는다.
        #expect(await call(router, session, "find", ["pattern": "^결과 보기$"]).text.contains("1줄"))
        #expect(await call(router, session, "find", ["pattern": "버튼"]).text.contains("찾은 곳 없음"))
        // 끝나지 않는 정규식이 앱을 붙잡지 못한다.
        let start = Date.now
        let slow = await call(router, session, "find", ["pattern": "^(a+)+$"])
        #expect(slow.text.contains("timeout") && Date.now.timeIntervalSince(start) < 10, "\(slow.text)")
    }

    @Test func 다운로드가_끝나면_경로를_받는다() async throws {
        let session = trusted(7)
        let attachment = "Content-Disposition: attachment; filename=\"report.csv\"\r\nContent-Type: text/csv"
        let (router, page, server) = try await open("<a href=/file>받기</a>", session, extra: ["/file": (attachment, "a,b,c")])
        #expect(await call(router, session, "downloads").text.contains("받은 파일이 없습니다"))
        _ = await call(router, session, "click", ["ref": try ref(page, "받기")])
        await eventually("승인을 묻는다") { !agents.approvals.pending.isEmpty }
        let early = await call(router, session, "downloads", ["timeout": 0])
        #expect(early.text.contains("기다리는 파일 1개"), "\(early.text)")
        async let waited = call(router, session, "downloads", ["timeout": 20])
        try await Task.sleep(for: .milliseconds(300))
        agents.approvals.answer(try #require(agents.approvals.pending.first).id, .allow)
        let done = await waited
        #expect(done.text.contains("완료 · \(paths.downloads)/report.csv · "), "\(done.text)")
        #expect(try String(contentsOfFile: paths.downloads + "/report.csv", encoding: .utf8) == "a,b,c")
        // 다른 AI가 받은 파일은 보이지 않는다.
        #expect(await call(router, trusted(8), "downloads").text.contains("받은 파일이 없습니다"))
        // 거절한 것은 기다리지 않는다.
        _ = await call(router, session, "click", ["ref": try ref(page, "받기")])
        await eventually("다시 묻는다") { !agents.approvals.pending.isEmpty }
        agents.approvals.answer(try #require(agents.approvals.pending.first).id, .deny)
        let refused = await call(router, session, "downloads", ["timeout": 5])
        #expect(refused.text.contains("거절함 · report.csv"), "\(refused.text)")
        #expect(session.downloads.count == 1)
        withExtendedLifetime(server) {}
    }

    @Test func 열린_메뉴가_접혀도_제자리를_누른다() async throws {
        let session = trusted(7)
        let (router, page, _) = try await open("""
            <style>#sub{display:none;height:60px} #menu:hover #sub{display:block}</style>
            <div role=button id=menu>제품<div id=sub>펼친 내용</div></div>
            <button onclick="o.textContent='첫째'">첫째 단추</button><br><br>
            <button onclick="o.textContent='둘째'">둘째 단추</button><p id=o></p>
            """, session)
        for (name, result) in [("첫째 단추", "첫째"), ("둘째 단추", "둘째")] {
            let opened = await call(router, session, "hover", ["ref": try ref(page, "제품")])
            #expect(opened.text.contains("펼친 내용"), "\(opened.text)")
            _ = await call(router, session, "click", ["ref": try ref(page, name)])
            let got = try await session.currentTab!.webView.callAsyncJavaScript("return o.textContent", contentWorld: .page) as? String
            #expect(got == result)
        }
    }

    @Test func 아직_바뀌는_페이지에서_찾으면_알린다() async throws {
        let session = trusted(7)
        let (router, _, _) = try await open("""
            <p>총액 1원</p><p id=t></p><script>
            // 가려진 창에서는 타이머가 느려지므로 메시지로 계속 바꾼다.
            const { port1, port2 } = new MessageChannel();
            port1.onmessage = () => { t.textContent = '시각 ' + Math.floor(performance.now() / 60); port2.postMessage(0); };
            addEventListener('start', () => port2.postMessage(0));</script>
            """, session)
        _ = try await script(session, "dispatchEvent(new Event('start'))")
        let found = await call(router, session, "find", ["pattern": "총액"])
        browser.store.close(try #require(session.currentTab))
        #expect(found.text.contains("1줄") && found.text.contains("loading: true"), "\(found.text)")
    }

    @Test func 늦은_응답과_닫힌_탭의_다운로드() async throws {
        let session = trusted(7), headers = "Content-Type: text/csv\r\nContent-Disposition: attachment; filename=\"a.csv\""
        let slow = try await TestServer(["/slow": (headers, "a")], delay: 2.5)
        let (router, page, server) = try await open(
            "<a href=/file>바로</a> <a href='\(slow.url("/slow"))'>느린 파일</a>", session, extra: ["/file": (headers, "a")])
        // 서버가 늦게 답해도 없다고 하지 않는다.
        _ = await call(router, session, "click", ["ref": try ref(page, "느린 파일")])
        let late = await callAnswering(.allow, router, session, "downloads", ["timeout": 15])
        #expect(late.asked.count == 1 && late.text.contains("완료 · "), "\(late.text)")

        // 묻는 동안 다른 곳으로 가거나 탭을 닫으면, 허용해도 계속 기다리지 않는다.
        let again = await call(router, session, "navigate", ["url": server.url("/").absoluteString])
        _ = await call(router, session, "click", ["ref": try ref(again.text, "바로")])
        await eventually("묻는다") { !agents.approvals.pending.isEmpty }
        browser.store.close(try #require(session.currentTab))
        if let request = agents.approvals.pending.first { agents.approvals.answer(request.id, .allow) }
        let start = Date.now
        let left = await call(router, session, "downloads", ["timeout": 10])
        #expect(!left.text.contains("기다리는") && Date.now.timeIntervalSince(start) < 2, "\(left.text)")
        withExtendedLifetime((server, slow)) {}
    }
}
