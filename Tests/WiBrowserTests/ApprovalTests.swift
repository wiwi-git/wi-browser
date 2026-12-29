import AppKit
import Foundation
import Testing
import WebKit
import WiProtocol

@testable import WiBrowser

/// 권한과 승인.
extension BrowserTests {
    /// 도구를 부르고, 승인을 물으면 답한다. 물은 제목을 함께 돌려준다.
    private func call(
        _ router: ToolRouter, _ session: Session, _ tool: String, answering answer: Approvals.Answer,
        before: () async throws -> Void = {}, _ values: [String: any Sendable]
    ) async throws -> (response: ToolResponse, title: String, detail: String) {
        async let response = call(router, session, tool, values)
        await eventually("승인을 묻는다") { !agents.approvals.pending.isEmpty }
        let request = try #require(agents.approvals.pending.first)
        try await before()
        agents.approvals.answer(request.id, answer)
        return (await response, request.title, request.detail)
    }

    private func open(_ body: String, _ session: Session, extra: [String: (headers: String, body: String)] = [:]) async throws
        -> (router: ToolRouter, page: String, server: TestServer)
    {
        let server = try await TestServer(["/": (html, body)].merging(extra) { a, _ in a })
        browser.window.contentView?.layoutSubtreeIfNeeded()
        let router = ToolRouter(agents: agents)
        let page = await call(router, session, "navigate", ["url": server.url("/").absoluteString])
        try #require(!page.isError, "\(page.text)")
        return (router, page.text, server)
    }

    @Test func 위험한_버튼은_승인해야_눌린다() async throws {
        let session = trusted(1)
        let (router, page, _) = try await open("""
            <button onclick="o.textContent += '송금됨'">송금하기</button><button onclick="o.textContent += '열림'">자세히</button><p id=o>상태: </p>
            <button id=c onclick="o.textContent += '바뀐버튼'">게시</button>
            """, session)
        let send = try ref(page, "송금하기"), post = try ref(page, "게시")
        let denied = try await call(router, session, "click", answering: .deny, ["ref": send])
        #expect(denied.title.contains("결제") && denied.detail.contains("송금하기"))
        #expect(denied.response.text.contains("denied"))
        let silent = try await call(router, session, "click", answering: .none, ["ref": send])
        #expect(silent.response.text.contains("no_answer"))
        // 승인은 한 번에만 쓰인다.
        let allowed = try await call(router, session, "click", answering: .allow, ["ref": send])
        #expect(allowed.response.text.contains("상태: 송금됨"), "\(allowed.response.text)")
        let again = try await call(router, session, "click", answering: .deny, ["ref": send])
        #expect(again.response.isError)
        let safe = await call(router, session, "click", ["ref": try! ref(page, "자세히")])
        #expect(safe.text.contains("상태: 송금됨열림"), "\(safe.text)")
        // 기다리는 동안 버튼이 바뀌면 승인을 쓰지 않는다.
        let tab = session.currentTab!
        let swapped = try await call(router, session, "click", answering: .allow, before: {
            _ = try await tab.webView.evaluateJavaScript("document.getElementById('c').textContent = '모두 삭제'; 1")
        }, ["ref": post])
        #expect(swapped.response.text.contains("stale_ref"), "\(swapped.response.text)")
    }

    @Test func 폼과_키로_보내는_것도_묻는다() async throws {
        let session = trusted(1)
        let (router, page, _) = try await open("""
            <form method=post onsubmit="event.preventDefault(); o.textContent = '보냄'"><input type=hidden name=method value=get>
            <label>답장 <textarea name=body></textarea></label><button>확인</button></form>
            <form onsubmit="event.preventDefault(); o.textContent = '찾음'"><label>검색어 <input name=q></label></form>
            <div style="cursor:pointer" onclick="o.textContent='묶음'">편지 묶음<button style="display:block;margin:auto" onclick="event.stopPropagation();o.textContent='지움'">삭제</button></div>
            <p id=o></p>
            """, session)
        _ = await call(router, session, "type", ["ref": try! ref(page, "답장"), "text": "내일 봬요"])
        let form = try await call(router, session, "click", answering: .allow, ["ref": try! ref(page, "확인")])
        #expect(form.detail.contains("내일 봬요"), "보낼 내용을 보여준다: \(form.detail)")
        #expect(form.response.text.contains("보냄"), "\(form.response.text)")
        let enter = try await call(router, session, "press", answering: .deny, ["ref": try! ref(page, "답장"), "key": "Enter"])
        #expect(enter.response.text.contains("denied"))
        let search = await call(router, session, "type", ["ref": try! ref(page, "검색어"), "text": "키보드", "submit": true])
        #expect(search.text.contains("찾음"), "\(search.text)")
        // 묶음의 ref를 눌러도 실제로는 안쪽 버튼이 눌리는 자리면 그 버튼으로 판단한다.
        let tab = session.currentTab!
        let where_ = try await tab.webView.evaluateJavaScript("(r => [r.x + r.width / 2, r.y + r.height / 2])(document.querySelector('div button').getBoundingClientRect())") as? [Double]
        let spot = try #require(where_)
        let inner = try await call(router, session, "click_at", answering: .deny, ["x": spot[0], "y": spot[1]])
        #expect(inner.title.contains("삭제"), "\(inner.title)")
    }

    @Test func 처음_보는_AI와_사이트는_묻는다() async throws {
        let server = try await TestServer(["/": (html, "<button onclick=\"o.textContent = '눌림'\">자세히</button><p id=o></p>")])
        browser.window.contentView?.layoutSubtreeIfNeeded()
        let router = ToolRouter(agents: agents)
        let stranger = Session(id: 1)
        stranger.introduce("누구\nClaude")
        let refused = try await call(router, stranger, "navigate", answering: .deny, ["url": server.url("/").absoluteString])
        #expect(refused.response.text.contains("denied") && store.tabs.count == 1)
        let still = await call(router, stranger, "navigate", ["url": server.url("/").absoluteString])
        #expect(still.isError)

        let session = Session(id: 2)
        session.introduce("codex-cli")
        let page = try await call(router, session, "navigate", answering: .always, ["url": server.url("/").absoluteString]).response.text
        #expect(agents.gate.permissions.clients == ["codex-cli"])
        let button = try ref(page, "자세히")
        let clicked = try await call(router, session, "click", answering: .always, ["ref": button])
        #expect(clicked.title.contains("127.0.0.1") && clicked.response.text.contains("눌림"), "\(clicked)")
        #expect(SitePermissions(paths: paths).level("127.0.0.1") == .act)

        // 거절한 사이트는 같은 연결에서 다시 묻지 않는다.
        agents.setPermission("127.0.0.1", nil)
        let other = Session(id: 3)
        other.admitted = true
        _ = await call(router, other, "navigate", ["url": server.url("/").absoluteString])
        let no = try await call(router, other, "click", answering: .deny, ["ref": button])
        #expect(no.response.isError)
        let quiet = await call(router, other, "click", ["ref": button])
        #expect(quiet.text.contains("denied") && agents.approvals.pending.isEmpty)
    }

    @Test func 차단한_사이트는_열지도_보여주지도_않는다() async throws {
        let session = trusted(1)
        let (router, page, server) = try await open("<title>비밀 제목</title><a id=a>이동</a><script>a.href = 'http://localhost:' + location.port + '/two'</script>", session, extra: ["/two": (html, "<p>차단된 내용</p>")])
        agents.setPermission("localhost", .block)
        let direct = await call(router, session, "navigate", ["url": "http://localhost:\(server.url("/").port!)/two"])
        #expect(direct.text.contains("denied"))
        let link = await call(router, session, "click", ["ref": try! ref(page, "이동")])
        #expect(link.text.contains("차단한 사이트") && !link.text.contains("차단된 내용"), "\(link.text)")
        agents.setPermission("127.0.0.1", .block)
        for tool in ["snapshot", "read_text", "screenshot"] {
            let out = await call(router, session, tool)
            #expect(out.text.contains("denied") && out.image == nil, "\(tool): \(out.text)")
        }
        let list = await call(router, session, "tabs", ["action": "list"])
        #expect(!list.text.contains("비밀 제목") && list.text.contains("차단한 사이트"), "\(list.text)")
        #expect(agents.gate.permissions.level("sub.localhost") == .block)
    }

    @Test func 멈추면_대기_중인_동작도_취소한다() async throws {
        let session = trusted(1)
        let (router, page, _) = try await open("<button onclick=\"o.textContent = '지움'\">삭제</button><p id=o>그대로</p>", session)
        router.pauseWait = 1
        let target = try ref(page, "삭제")
        async let waiting = call(router, session, "click", ["ref": target])
        await eventually("승인을 묻는다") { !agents.approvals.pending.isEmpty }
        agents.pause(session, "일시정지")
        #expect(await waiting.text.contains("paused"))
        #expect(agents.approvals.pending.isEmpty)
        let blocked = await call(router, session, "snapshot")
        #expect(blocked.text.contains("paused"))
        router.pauseWait = 10
        async let held = call(router, session, "snapshot")
        try await Task.sleep(for: .milliseconds(300))
        session.resume()
        #expect(await held.text.contains("resumed"))
        #expect(await call(router, session, "snapshot").text.contains("그대로"))
    }

    @Test func 사용자가_AI_탭을_만지면_멈춘다() async throws {
        let session = trusted(1)
        let (router, page, _) = try await open("<label>이름 <input></label><p>본문</p>", session)
        let tab = session.currentTab!
        browser.window.orderFront(nil)
        store.select(tab)
        browser.window.contentView?.layoutSubtreeIfNeeded()
        // AI가 보낸 키는 페이지가 쓰지 않아도 사용자의 입력으로 보지 않는다.
        _ = await call(router, session, "type", ["ref": try! ref(page, "이름"), "text": "가"])
        for key in ["Escape", "PageUp", "Tab"] { _ = await call(router, session, "press", ["key": key]) }
        #expect(!session.isPaused, "\(session.pauseReason ?? "")")

        func click(_ point: CGPoint) {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                NSApp.sendEvent(NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: browser.window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!)
            }
        }
        let middle = tab.webView.convert(CGPoint(x: tab.webView.bounds.midX, y: tab.webView.bounds.midY), to: nil)
        // 사용자에게 넘긴 동안에는 만져도 멈추지 않는다.
        session.handover = Session.Handover(reason: "로그인")
        click(middle)
        #expect(!session.isPaused)
        session.handover = nil
        click(middle)
        #expect(session.isPaused)
        browser.window.orderOut(nil)
    }

    @Test func 승인_막대를_누른_것이_페이지로_새지_않는다() async throws {
        let session = trusted(1)
        let (router, page, _) = try await open("<button>송금하기</button>", session)
        let tab = session.currentTab!
        browser.window.orderFront(nil)
        store.select(tab)
        let target = try ref(page, "송금하기")
        async let waiting = call(router, session, "click", ["ref": target])
        await eventually("승인을 묻는다") { !agents.approvals.pending.isEmpty }
        let area = tab.webView.convert(tab.webView.bounds, to: nil)
        // 막 나타났을 때와 버튼이 켜진 뒤 모두, 막대의 어느 곳도 웹페이지가 받지 않는다.
        for wait in [50, 700] {
            try await Task.sleep(for: .milliseconds(wait))
            browser.window.contentView?.layoutSubtreeIfNeeded()
            let leaks = stride(from: area.minX + 5, to: area.maxX, by: 20).filter { x in
                let hit = browser.window.contentView?.superview?.hitTest(CGPoint(x: x, y: area.maxY - 20))
                return hit?.isDescendant(of: tab.webView) == true
            }
            #expect(leaks.isEmpty, "\(wait)ms: \(leaks)")
        }
        // [거절]을 빠르게 두 번 누른다. 막대가 사라진 자리의 두 번째 클릭도 페이지로 가면 안 된다.
        let deny = CGPoint(x: area.maxX - 99, y: area.maxY - 21)
        for count in 1...2 {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                NSApp.sendEvent(NSEvent.mouseEvent(
                    with: type, location: deny, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: browser.window.windowNumber, context: nil, eventNumber: count, clickCount: count, pressure: 1)!)
            }
            try await Task.sleep(for: .milliseconds(120))
        }
        #expect(agents.approvals.pending.isEmpty, "거절 버튼이 눌린다")
        #expect(!session.isPaused, "두 번째 클릭이 페이지로 갔다")
        #expect(await waiting.text.contains("denied"))
        browser.window.orderOut(nil)
    }

    @Test func 사용자에게_넘기고_기다린다() async throws {
        let session = trusted(1)
        let (router, _, _) = try await open("<p>로그인</p>", session)
        async let asked = call(router, session, "ask_user", ["reason": "로그인해 주세요"])
        await eventually("넘김") { session.handover != nil }
        let other = await call(router, session, "snapshot")
        #expect(other.text.contains("ask_user"))
        session.handover?.done = true
        #expect(await asked.text.contains("마쳤습니다"))
        async let again = call(router, session, "ask_user", ["reason": "한 번 더"])
        await eventually("넘김") { session.handover != nil }
        session.handover?.done = false
        #expect(await again.text.contains("denied"))
    }

    @Test func 다운로드와_확인창을_묻는다() async throws {
        let session = trusted(1)
        let (router, page, server) = try await open("""
            <a href="/f" download>받기</a><button onclick="o.textContent = confirm('정말요?') ? '지움' : '취소됨'">삭제</button><p id=o></p>
            """, session, extra: ["/f": ("Content-Type: application/octet-stream", "파일")])
        let start = await call(router, session, "click", ["ref": try! ref(page, "받기")])
        #expect(start.text.contains("승인을 기다리는"), "\(start.text)")
        await eventually("승인을 묻는다") { !agents.approvals.pending.isEmpty }
        agents.approvals.answer(agents.approvals.pending[0].id, .allow)
        await eventually("받는다") { store.downloads.items.first.map { if case .done = $0.state { true } else { false } } == true }
        withExtendedLifetime(server) {}

        let target = try ref(page, "삭제")
        async let deleted = call(router, session, "click", ["ref": target])
        await eventually("승인을 묻는다") { !agents.approvals.pending.isEmpty }
        agents.approvals.answer(agents.approvals.pending[0].id, .allow)
        await eventually("확인창도 묻는다") { agents.approvals.pending.first?.detail == "정말요?" }
        agents.approvals.answer(try #require(agents.approvals.pending.first).id, .allow)
        #expect(await deleted.text.contains("지움"))
    }

    @Test func 기록에_입력한_글을_남기지_않는다() async throws {
        let session = trusted(1)
        let (router, page, _) = try await open("<label>이름 <input></label>", session)
        _ = await call(router, session, "type", ["ref": try! ref(page, "이름"), "text": "비밀이야기"])
        let entry = try #require(session.entries.last)
        #expect(entry.title == "입력" && entry.detail.contains("5자") && !entry.detail.contains("비밀이야기"), "\(entry.detail)")
    }
}
