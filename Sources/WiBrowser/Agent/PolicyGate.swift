import Foundation
import WebKit
import WiProtocol

/// 권한 검사를 통과했다는 증거. 이 파일에서만 만들 수 있어, 검사를 빠뜨린 도구는 컴파일되지 않는다.
struct Authorization: InputPermit {
    let tab: Tab
    var webView: WKWebView { tab.webView }
    fileprivate init(_ tab: Tab) { self.tab = tab }
}

/// 모든 도구 호출이 지나는 권한 검사. AI나 브리지가 보낸 값으로는 허용되지 않는다.
@MainActor
final class PolicyGate {
    let approvals: Approvals
    let permissions: SitePermissions
    init(approvals: Approvals, permissions: SitePermissions) {
        self.approvals = approvals
        self.permissions = permissions
    }

    /// 처음 연결한 AI는 사용자가 허용해야 한다.
    func admit(_ session: Session) async throws {
        if session.admitted == nil, permissions.clients.contains(session.client) { session.admitted = true }
        if session.admitted == nil {
            let from = session.program.isEmpty ? "" : "\n실행한 프로그램: \(session.program)"
            let answer = try await ask(
                session, "\(session.client)이(가) 브라우저에 연결하려고 합니다",
                "이름은 프로그램이 스스로 밝힌 것입니다.\(from)", canRemember: true)
            session.admitted = answer != .deny
            if answer == .always { permissions.setClient(session.client, allowed: true) }
        }
        if session.admitted == false { throw ToolError("denied", "사용자가 이 AI의 연결을 허용하지 않았습니다. 사용자에게 알리세요.") }
    }

    func checkRead(_ host: String) throws {
        if permissions.level(host) == .block { throw Self.blocked }
    }

    /// 무엇을 누르는지 앱이 직접 확인하고 권한을 검사한다. 사용자를 기다리는 동안 내용이 바뀌면 거절한다.
    func authorize(
        _ session: Session, _ tab: Tab, key: String? = nil, _ read: () async throws -> Intent
    ) async throws -> Authorization {
        while true {
            let intent = try await read()
            let risk = Risk.of(intent, key: key)
            let top = tab.page.host
            var hosts = [top]
            if let inner = intent.host, !inner.isEmpty, inner != top { hosts.append(inner) }
            guard try await checkAct(session, hosts: hosts, intent: intent, risk: risk) else { return Authorization(tab) }
            // 사이트만 허용받았으면, 기다리는 동안 버튼이 바뀌었을 수 있으니 처음부터 다시 본다.
            if risk == nil { continue }
            guard tab.page.host == top, try await read() == intent else {
                throw ToolError("stale_ref", "승인을 기다리는 동안 페이지가 바뀌어 실행하지 않았습니다. snapshot을 다시 호출하세요.")
            }
            tab.ai?.lastApproval = .now
            return Authorization(tab)
        }
    }

    /// 조작을 허용한다. 사용자에게 물었으면 true.
    /// `hosts`는 페이지의 도메인과, 요소가 다른 도메인의 프레임에 있으면 그 도메인.
    private func checkAct(_ session: Session, hosts: [String], intent: Intent, risk: Risk?) async throws -> Bool {
        let hosts = hosts.map(SitePermissions.normalize)
        for host in hosts { try checkRead(host) }
        let missing = hosts.filter { permissions.level($0) != .act && !session.grantedSites.contains($0) }
        if missing.contains(where: session.refusedSites.contains) { throw Self.refused }
        let place = hosts.map { $0.isEmpty ? "주소 없는 페이지" : $0 }.joined(separator: " 안의 ")
        if let risk {
            let name = Self.oneLine(intent.editable ? intent.form?.label ?? intent.name : intent.name, 60)
            let fields = intent.fields.map { Self.oneLine($0, 120) }.joined(separator: "\n")
            let answer = try await ask(
                session, "\(session.label): \(place)에서 \(risk.rawValue)", "누를 곳: “\(name)”" + (fields.isEmpty ? "" : "\n" + fields))
            if answer == .deny {
                throw ToolError("denied", "사용자가 이 동작(\(risk.rawValue))을 허용하지 않았습니다. 다른 방법으로 시도하지 말고 사용자에게 알리세요.")
            }
            return true
        }
        if missing.isEmpty { return false }
        let answer = try await ask(
            session, "\(session.label)이(가) \(place)을(를) 조작하려고 합니다", "클릭과 입력을 허용할까요? 결제, 전송, 삭제는 그때마다 다시 묻습니다.",
            canRemember: true)
        if answer == .deny {
            session.refusedSites.formUnion(missing)
            throw Self.refused
        }
        session.grantedSites.formUnion(missing)
        if answer == .always { missing.forEach { permissions.set($0, .act) } }
        return true
    }

    /// 주소를 여는 것만으로 실행되는 동작을 묻는다.
    func checkNavigate(_ session: Session, _ url: URL) async throws {
        try checkRead(url.host() ?? "")
        guard let risk = Risk.of(url: url) else { return }
        let answer = try await ask(
            session, "\(session.label): \(url.host() ?? "")에서 \(risk.rawValue)일 수 있는 주소", Self.oneLine(url.absoluteString, 200))
        if answer == .deny { throw ToolError("denied", "사용자가 이 주소를 여는 것을 허용하지 않았습니다. 사용자에게 알리세요.") }
    }

    func authorizeUpload(
        _ session: Session, _ tab: Tab, host: String, file: (url: URL, size: Int)
    ) async throws -> Authorization {
        try checkRead(host)
        let size = ByteCountFormatter.string(fromByteCount: Int64(file.size), countStyle: .file)
        let answer = try await ask(session, "\(session.label)이(가) \(host)에 파일을 올리려고 합니다", "\(file.url.path) (\(size))")
        if answer == .deny { throw ToolError("denied", "사용자가 파일 업로드를 허용하지 않았습니다. 다른 방법으로 시도하지 마세요.") }
        return Authorization(tab)
    }

    private func ask(
        _ session: Session, _ title: String, _ detail: String, canRemember: Bool = false
    ) async throws -> Approvals.Answer {
        let left = ContinuousClock.now.duration(to: session.askUntil) / .seconds(1)
        let answer = await approvals.ask(
            title, detail: detail, session: session, canRemember: canRemember, timeout: max(5, left))
        try Task.checkCancellation()
        if answer == .none {
            throw ToolError("no_answer", "사용자가 아직 답하지 않아 실행하지 않았습니다. 앱에서 승인해 달라고 알린 뒤 다시 시도하세요.")
        }
        return answer
    }

    private static let blocked = ToolError("denied", "사용자가 차단한 사이트입니다. 다른 방법으로 시도하지 마세요.")
    private static let refused = ToolError("denied", "사용자가 이 사이트의 조작을 허용하지 않았습니다. 읽기만 하거나 사용자에게 알리세요.")

    /// 웹페이지가 정한 글로 승인창의 모양을 흉내 내지 못하게 한 줄로 줄인다.
    nonisolated static func oneLine(_ text: String, _ limit: Int) -> String {
        let clean = text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .format }
        let line = String(String.UnicodeScalarView(clean))
        return line.count > limit ? line.prefix(limit) + "…" : line
    }

    // MARK: 값 검사

    nonisolated static func checkedURL(_ text: String?) throws -> URL {
        guard let text, let url = URL(string: text.contains("://") ? text : "https://" + text),
            let scheme = url.scheme?.lowercased(), url.host() != nil
        else { throw ToolError("bad_url", "주소를 이해하지 못했습니다.") }
        guard scheme == "http" || scheme == "https" else {
            throw ToolError("denied", "http와 https 주소만 열 수 있습니다.")
        }
        return url
    }

    /// 올릴 수 있는 파일인지 보고, 링크를 풀어 실제 파일을 돌려준다.
    nonisolated static func checkedFile(_ path: String?) throws -> (url: URL, size: Int) {
        guard let path, path.hasPrefix("/") else { throw ToolError("bad_path", "파일의 절대 경로가 필요합니다.") }
        let url = URL(filePath: path).resolvingSymlinksInPath()
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true
        else { throw ToolError("bad_path", "파일이 없거나 일반 파일이 아닙니다.") }
        return (url, values.fileSize ?? 0)
    }

    nonisolated static func checkTyping(secret: Bool) throws {
        if secret { throw ToolError("denied", "비밀번호와 카드 정보 칸은 사용자가 직접 입력해야 합니다. ask_user로 부탁하세요.") }
    }
}
