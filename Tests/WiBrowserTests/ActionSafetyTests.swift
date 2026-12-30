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

    @Test func 메뉴가_늦게_닫혀도_다음_클릭이_제자리에_간다() async throws {
        let session = trusted(7)
        // 느린 페이지. 단추를 뗀 것이 메뉴가 닫히기 전에 닿으면 WebKit이 버리고, 손잡이가 마우스를 계속 붙잡는다.
        let (router, page, _) = try await open("""
            <style>.k{width:200px;height:40px;background:#ddd;margin:4px}</style>
            <div class=k id=knob role=button>손잡이</div><div class=k id=own role=button>사이트 메뉴</div><label>이름 <input id=name></label>
            <iframe id=f width=300 height=80 srcdoc="<div id=in role=button style='width:200px;height:40px;background:#ddd'>안쪽</div>"></iframe>
            <script>const slow = () => { const t = performance.now(); while (performance.now() - t < 150); };
            window.ups = []; window.seen = null;
            const hold = d => { for (const k of d.querySelectorAll('[role=button]')) { k.onpointerdown = e => k.setPointerCapture(e.pointerId); k.onpointerup = e => ups.push(k.id + e.button); k.oncontextmenu = e => { slow(); seen = e.defaultPrevented; if (k.id === 'own') e.preventDefault(); if (k.id !== 'in') e.stopPropagation(); }; } };
            hold(document); f.onload = () => hold(f.contentDocument); if (f.contentDocument.getElementById('in')) hold(f.contentDocument);</script>
            """, session)
        let name = try ref(page, "이름")
        for (button, id) in [("손잡이", "knob"), ("사이트 메뉴", "own"), ("안쪽", "in")] {
            _ = try await script(session, "document.activeElement.blur(); ups.length = 0; return 1")
            let start = ContinuousClock.now
            _ = await call(router, session, "click", ["ref": try ref(page, button), "button": "right"])
            #expect(ContinuousClock.now - start < .seconds(2.5), "오지 않을 메뉴를 기다리지 않는다")
            #expect(try await script(session, "return seen") == "0", "페이지가 볼 때는 아직 취소되지 않았다")
            let typed = await call(router, session, "type", ["ref": name, "text": id])
            #expect(try await script(session, "return ups.join() + ' ' + document.getElementById('name').value") == "\(id)2 \(id)", "\(typed.text)")
        }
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

    @Test func 이름이_같아도_다른_버튼이면_누르지_않는다() async throws {
        let session = trusted(7)
        let (router, _, _) = try await open("""
            <style>button{display:block;height:40px}</style><div id=rows><button onclick="o.textContent='A'">삭제</button></div><p id=o>없음</p>
            """, session)
        _ = await call(router, session, "screenshot")
        let at = try await center(session, "button"), tab = try #require(session.currentTab)
        let swapped = try await call(router, session, "click_at", answering: .allow, before: {
            _ = try await tab.webView.evaluateJavaScript(
                "rows.insertAdjacentHTML('afterbegin', `<button onclick=\"o.textContent='B'\">삭제</button>`); 1")
        }, ["x": Double(at.x), "y": Double(at.y)])
        #expect(swapped.response.text.contains("stale_ref"), "\(swapped.response.text)")
        #expect(try await script(session, "return o.textContent") == "없음")
    }

    @Test func 끌기_시작하면_나타나는_휴지통에_놓지_않는다() async throws {
        for draggable in ["true", "false"] {
            let session = trusted(7)
            let (router, page, _) = try await open("""
                <style>div,section{width:200px;height:40px;background:#ddd} #trash{display:none}</style>
                <div role=button id=card draggable=\(draggable)>카드</div><br><br><section id=box><div role=button id=place>자리</div><div id=trash>🗑</div></section><p id=o>없음</p>
                <script>const show = () => { trash.style.display = 'block'; place.style.display = 'none'; };
                card.ondragstart = e => { e.dataTransfer.setData('text/plain', 'x'); show(); };
                if (!card.draggable) card.onmousedown = show;
                box.ondragover = e => e.preventDefault(); box.ondrop = () => o.textContent = '지워짐'; box.onmouseup = () => o.textContent = '지워짐';</script>
                """, session)
            let done = await callAnswering(
                .allow, router, session, "drag", ["ref": try ref(page, "카드"), "to_ref": try ref(page, "자리")])
            #expect(done.asked.isEmpty && done.text.contains("놓지 않았습니다"), "\(done.text)")
            #expect(try await script(session, "return o.textContent") == "없음", "draggable=\(draggable)")
        }
    }

    @Test func 더블클릭의_두_번째도_확인한다() async throws {
        let session = trusted(7)
        let (router, page, _) = try await open("""
            <button id=a style="position:absolute;top:80px" onclick="b.style.display='block'">열기</button>
            <button id=b style="position:absolute;top:80px;display:none" onclick="o.textContent='지워짐'">삭제</button><p id=o>없음</p>
            <button ondblclick="o.textContent='두 번'">보통</button>
            """, session)
        let twice = await callAnswering(.allow, router, session, "click", ["ref": try ref(page, "열기"), "double": true])
        #expect(twice.text.contains("두 번째는 누르지"), "\(twice.text)")
        #expect(try await script(session, "return o.textContent") == "없음")
        _ = await call(router, session, "click", ["ref": try ref(page, "보통"), "double": true])
        #expect(try await script(session, "return o.textContent") == "두 번")
    }

    @Test func 올리면_모양이_바뀌는_버튼도_한_번만_묻는다() async throws {
        let session = trusted(7)
        let (router, page, _) = try await open("""
            <button id=del-item class=icon style="width:60px;height:40px" data-action=delete onmouseover="this.className='icon hovered'" onclick="o.textContent='지워짐'"></button><p id=o>없음</p>
            <button>끝</button>
            """, session)
        let number = try #require(page.firstMatch(of: /\[(e\d+)\] 버튼 ""/)).1
        let once = await callAnswering(.allow, router, session, "click", ["ref": String(number)])
        #expect(once.asked.count == 1, "\(once.asked)")
        #expect(try await script(session, "return o.textContent") == "지워짐")
    }

    @Test func 상자_가운데의_드롭다운은_누르지_않는다() async throws {
        let session = trusted(7)
        let (router, page, _) = try await open("""
            <div role=button aria-label=상자 style="width:300px;height:60px"><select style="width:300px;height:60px"><option>하나</select></div>
            """, session)
        let box = await callAnswering(.allow, router, session, "click", ["ref": try ref(page, "상자")])
        #expect(box.text.contains("use_select"), "\(box.text)")
    }

    @Test func 앞의_드롭다운이_만드는_항목도_채운다() async throws {
        let session = trusted(7)
        let (router, page, _) = try await open("""
            <label>시도 <select id=a onchange="setTimeout(() => { b.disabled = false; b.innerHTML = '<option>강남구<option>서초구'; }, 400)"><option>선택<option>서울</select></label>
            <label>구 <select id=b disabled><option>먼저 시도를 고르세요</select></label>
            """, session)
        let filled = await call(router, session, "fill_form", ["fields": [
            ToolArguments.Field(ref: try ref(page, "시도"), value: "서울"), .init(ref: try ref(page, "구"), value: "서초구"),
        ]])
        #expect(try await script(session, "return a.value + b.value") == "서울서초구", "\(filled.text)")
    }

    @Test func 이름_없는_버튼이_위험해지면_묻는다() async throws {
        let session = trusted(7)
        let (router, page, _) = try await open("""
            <button class=archive style="width:60px;height:40px" onmouseover="this.className='delete'" onclick="o.textContent='지워짐'"></button><p id=o>없음</p>
            """, session)
        let number = try #require(page.firstMatch(of: /\[(e\d+)\] 버튼 ""/)).1
        let denied = await callAnswering(.deny, router, session, "click", ["ref": String(number)])
        #expect(denied.asked.count == 1, "\(denied.asked)")
        #expect(try await script(session, "return o.textContent") == "없음")
    }

    @Test func 따라다니는_카드도_제자리에_놓는다() async throws {
        let session = trusted(7)
        let (router, page, _) = try await open("""
            <style>.c,section{width:220px;height:40px;background:#ddd;margin:4px}</style>
            <div class=c role=button aria-label=카드 id=card>할 일 1 <button>삭제</button></div>
            <div class=c id=row><span id=text>할 일 2</span> <button>삭제</button></div>
            <section id=keep>보관함</section><section id=trash><span id=label>휴지통</span></section><p id=o>없음</p>
            <script>let down = null;
            card.onpointerdown = e => { down = e; label.textContent = '놓으면 삭제'; };
            addEventListener('pointermove', e => { if (down) card.style.transform = `translate(${e.clientX - down.clientX}px, ${e.clientY - down.clientY}px)`; });
            addEventListener('pointerup', e => { if (!down) return; down = null; card.style.transform = ''; label.textContent = '휴지통';
              const place = document.elementsFromPoint(e.clientX, e.clientY).find(n => ['row', 'keep', 'trash'].includes(n.id)); if (place) o.textContent = place.id; });</script>
            """, session)
        func drag(to selector: String) async throws -> (asked: [String], text: String) {
            _ = await call(router, session, "screenshot")
            let start = try await center(session, "#card"), end = try await center(session, selector)
            return await callAnswering(.allow, router, session, "drag", [
                "x": Double(start.x), "y": Double(start.y), "to_x": Double(end.x), "to_y": Double(end.y),
            ])
        }
        // 삭제 버튼이 달린 카드와 행은 휴지통이 아니다.
        for (selector, place) in [("#text", "row"), ("#keep", "keep")] {
            let moved = try await drag(to: selector)
            #expect(moved.asked.isEmpty, "\(moved.asked)")
            #expect(try await script(session, "return o.textContent") == place, "\(moved.text)")
        }
        // 카드가 휴지통을 가려도, 승인했으면 놓는다.
        let thrown = try await drag(to: "#label")
        #expect(thrown.asked.count == 1, "\(thrown.asked)")
        #expect(try await script(session, "return o.textContent") == "trash", "\(thrown.text)")
        _ = page
    }

    @Test func 링크나_버튼이_든_휴지통도_알아본다() async throws {
        let session = trusted(7)
        let (router, _, _) = try await open("""
            <style>div,li{display:block;width:300px;height:40px;background:#ddd;margin:4px} a,button{float:right}</style>
            <div id=card role=button>카드</div>
            <li id=a><a href="#x">휴지통</a></li><div id=b>여기에 놓아 삭제 <button>취소</button></div><div id=c>할 일 2 <button>삭제</button></div>
            """, session)
        for (id, asks) in [("a", true), ("b", true), ("c", false)] {
            _ = await call(router, session, "screenshot")
            let start = try await center(session, "#card"), box = try await center(session, "#\(id)")
            // 안쪽 링크나 버튼이 아니라 상자의 빈 곳에 놓는다.
            let done = await callAnswering(.deny, router, session, "drag", [
                "x": Double(start.x), "y": Double(start.y), "to_x": Double(box.x), "to_y": Double(box.y),
            ])
            #expect(done.asked.isEmpty != asks, "\(id): \(done.asked) \(done.text)")
        }
    }
}
