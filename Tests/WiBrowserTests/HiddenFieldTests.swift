import Foundation
import Testing

@testable import WiBrowser

/// 화면에 안 보이게 숨긴 입력 칸. 사람은 라벨이나 편집기의 본문을 눌러 쓴다.
extension BrowserTests {
    @Test func 라벨만_보이는_칸을_라벨로_누른다() async throws {
        let session = trusted(7), file = NSTemporaryDirectory() + "wi-hidden-upload.txt"
        try "비밀아님".write(toFile: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(atPath: file) }
        let (router, page, _) = try await open("""
            <style>.h{position:absolute;width:1px;height:1px;opacity:0}</style>
            <label>파일 열기<input type=file class=h onchange="o.textContent='열림 '+files[0].name"></label><br>
            <label for=n style="display:inline-block">사진 고르기</label><input type=file id=n style="display:none" onchange="o.textContent='고름 '+files[0].name"><br>
            <label><a href="#x">약관 보기</a><br>모두 동의<input type=checkbox class=h onchange="o.textContent='동의 '+checked"></label><br>
            <label style="display:none">안 보임<input type=file class=h aria-label=외딴칸></label>
            <input type=file class=h aria-label=혼자><p id=o>없음</p>
            """, session)
        for (name, result) in [("파일 열기", "열림"), ("사진 고르기", "고름")] {
            let sent = await callAnswering(.allow, router, session, "upload", ["ref": try ref(page, name), "path": file])
            #expect(sent.asked.count == 1, "\(sent)")
            #expect(try await script(session, "return o.textContent") == "\(result) wi-hidden-upload.txt", "\(sent.text)")
        }
        _ = await call(router, session, "click", ["ref": try ref(page, "약관 보기 모두 동의")])
        #expect(try await script(session, "return o.textContent + location.hash") == "동의 true", "라벨 안의 링크를 누르지 않는다")
        // 누를 라벨이 없으면 묻지 않고 알린다.
        let alone = await callAnswering(.allow, router, session, "upload", ["ref": try ref(page, "혼자"), "path": file])
        #expect(alone.asked.isEmpty && alone.text.contains("not_visible"), "\(alone.text)")
        #expect(!page.contains("외딴칸"))
    }

    @Test func 숨은_칸이_키를_받고_있으면_바로_쓴다() async throws {
        let session = trusted(7)
        let editor = """
            <div id=paper style="width:300px;height:80px;background:#eee" onmousedown="event.preventDefault(); t.focus()">본문</div>
            <textarea id=t aria-label="문서 편집 입력" style="position:absolute;left:-9999px;width:1px;height:1px;opacity:0" oninput="paper.textContent=value"></textarea>
            <input id=p type=password aria-label=암호 style="position:absolute;width:1px;height:1px;opacity:0">
            """
        for framed in [false, true] {
            let inner = editor.replacingOccurrences(of: "\"", with: "&quot;")
            let (router, page, _) = try await open(framed ? "<iframe id=f width=400 height=200 srcdoc=\"\(inner)\"></iframe>" : editor, session)
            let field = try ref(page, "문서 편집 입력"), root = framed ? "f.contentDocument" : "document"
            let early = await call(router, session, "type", ["ref": field, "text": "안녕"])
            #expect(early.text.contains("not_visible") && early.text.contains("click_at"), "\(early.text)")
            let place = try await center(session, framed ? "#f" : "#paper")
            _ = await call(router, session, "screenshot")
            _ = await call(router, session, "click_at", ["x": Double(place.x), "y": framed ? Double(place.y) - 60 : Double(place.y)])
            let typed = await call(router, session, "type", ["ref": field, "text": "안녕"])
            #expect(try await script(session, "return \(root).getElementById('paper').textContent") == "안녕", "\(framed) \(typed.text)")
            // 비밀번호 칸은 키를 받고 있어도 쓰지 않는다.
            _ = try await script(session, "\(root).getElementById('p').focus(); return 1")
            let secret = await call(router, session, "type", ["ref": try ref(page, "암호"), "text": "1234"])
            let kept = try await script(session, "return \(root).getElementById('p').value")
            #expect(secret.isError && kept.isEmpty, "\(secret.text)")
            // 다른 칸이 키를 받고 있으면 쓰지 않는다.
            let other = await call(router, session, "type", ["ref": field, "text": "잘못"])
            #expect(other.text.contains("not_visible"), "\(other.text)")
        }
    }

    @Test func 페이지가_만든_파일도_이름과_사이트를_보고_승인한다() async throws {
        let session = trusted(7)
        let make = "const a = document.createElement('a'); a.href = window.URL.createObjectURL(new Blob(['가나'])); a.download = 'biz_plan-수정.hwp'; a.click();"
        let (router, page, _) = try await open("<button onclick=\"\(make)\">저장</button><button onclick=\"\(make) window.URL.revokeObjectURL(a.href)\">바로 지움</button>", session)
        let save = try ref(page, "저장")
        func press(_ answer: Approvals.Answer) async throws -> (asked: [String], text: String) {
            _ = await call(router, session, "click", ["ref": save])
            return await callAnswering(answer, router, session, "downloads", ["timeout": 10])
        }
        let denied = try await press(.deny)
        #expect(denied.asked.count == 1 && denied.asked[0].contains("127.0.0.1에서") && denied.asked[0].contains("biz_plan-수정.hwp"), "\(denied.asked)")
        #expect(denied.text.contains("사용자가 거절함 · biz_plan-수정.hwp") && session.downloads.isEmpty && store.downloads.items.isEmpty, "\(denied.text)")
        let allowed = try await press(.allow)
        #expect(allowed.asked.count == 1 && allowed.text.contains("완료") && allowed.text.contains("biz_plan-수정.hwp"), "\(allowed)")
        #expect(try String(contentsOfFile: store.paths.downloads + "/biz_plan-수정.hwp", encoding: .utf8) == "가나")
        // 주소를 바로 지우는 페이지도 많다.
        let quick = try ref(page, "바로 지움")
        _ = await call(router, session, "click", ["ref": quick])
        let kept = await callAnswering(.allow, router, session, "downloads", ["timeout": 5])
        #expect(kept.asked.count == 1, "\(kept)")
        let tab = try #require(session.currentTab)
        #expect(tab.ai?.waitingDownloads == 0)
    }

    /// 디스크에 적힌 이름 그대로. FileManager와 문자열 비교는 풀린 이름과 합친 이름을 같다고 본다.
    private func rawNames(in folder: String) -> [[UInt8]] {
        guard let stream = opendir(folder) else { return [] }
        defer { closedir(stream) }
        var names: [[UInt8]] = []
        while let entry = readdir(stream) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: UInt8.self, capacity: Int(entry.pointee.d_namlen)) { Array(UnsafeBufferPointer(start: $0, count: Int(entry.pointee.d_namlen))) }
            }
            if name.first != UInt8(ascii: ".") { names.append(name) }
        }
        return names.sorted { $0.lexicographicallyPrecedes($1) }
    }

    @Test func 받은_파일의_한글_이름을_풀어_쓰지_않는다() async throws {
        let session = trusted(7), encoded = "보고서.txt".addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        let (router, page, server) = try await open("""
            <button onclick="const a = document.createElement('a'); a.href = window.URL.createObjectURL(new Blob(['가나'])); a.download = '계획-수정.hwp'; a.click()">만든 파일</button>
            <a href="/f">서버 파일</a>
            """, session, extra: ["/f": ("Content-Type: application/octet-stream\r\nContent-Disposition: attachment; filename*=UTF-8''\(encoded)", "다")])
        for name in ["만든 파일", "만든 파일", "서버 파일"] {
            let clicked = await call(router, session, "click", ["ref": try ref(page, name)])
            let done = await callAnswering(.allow, router, session, "downloads", ["timeout": 10])
            #expect(done.asked.count == 1 && !done.text.contains("실패"), "\(done) \(clicked.text)")
        }
        withExtendedLifetime(server) {}
        let folder = store.paths.downloads
        #expect(rawNames(in: folder) == ["계획-수정 2.hwp", "계획-수정.hwp", "보고서.txt"].map { Array($0.precomposedStringWithCanonicalMapping.utf8) },
            "\(rawNames(in: folder).map { String(decoding: $0, as: UTF8.self).unicodeScalars.count })")
        // AI에게 알려 주는 경로의 글자도 합친 것이고, 그 경로로 열린다.
        let told = await call(router, session, "downloads").text
        for path in ["계획-수정 2.hwp", "계획-수정.hwp", "보고서.txt"].map({ folder + "/" + $0 }) {
            #expect(Array(told.utf8).firstRange(of: Array(path.utf8)) != nil, "\(told)")
            #expect(FileManager.default.fileExists(atPath: path))
        }
        #expect(try String(contentsOfFile: folder + "/보고서.txt", encoding: .utf8) == "다")
    }
}
