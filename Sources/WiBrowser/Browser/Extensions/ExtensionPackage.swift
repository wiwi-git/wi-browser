import Foundation
import WebKit

struct ExtensionProblem: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// 사용자가 고른 확장을 앱의 폴더로 복사하고, 무엇에 접근하는지 읽는다.
enum ExtensionPackage {
    /// 확장이 요구한 권한과 사이트. 사용자가 확인한 것을 적어 두고, 켤 때 이만큼만 준다.
    struct Grant: Codable, Equatable {
        var permissions: Set<String>
        var sites: Set<String>

        @MainActor
        init(_ found: WKWebExtension) {
            permissions = Set(ExtensionPackage.permissions(found).map(\.rawValue))
            sites = Set(found.allRequestedMatchPatterns.map(\.string))
        }
    }

    /// 복사한 뒤 `manifest.json`이 있는 폴더를 돌려준다. 압축 안에 폴더가 한 겹 더 있는 경우가 많다.
    @concurrent
    static func copy(_ source: URL, to target: URL) async throws -> URL {
        let files = FileManager.default
        var isFolder: ObjCBool = false
        guard files.fileExists(atPath: source.path, isDirectory: &isFolder) else { throw ExtensionProblem("파일이 없습니다.") }
        // 엉뚱한 폴더를 고르면 통째로 복사하지 않도록 먼저 본다.
        guard !isFolder.boolValue || files.fileExists(atPath: source.appending(path: "manifest.json").path) else { throw notExtension }
        guard try size(of: source) < limit else { throw tooBig }
        if isFolder.boolValue { try files.copyItem(at: source, to: target) } else { try unzip(source, to: target) }

        // 확장 밖의 파일을 가리키는 링크로 사용자의 파일을 읽지 못하게 한다.
        if let link = try firstLink(in: target) { throw ExtensionProblem("다른 파일을 가리키는 링크가 들어 있어 추가할 수 없습니다: \(link)") }
        let inner = try files.contentsOfDirectory(at: target, includingPropertiesForKeys: nil).filter { $0.lastPathComponent != "__MACOSX" }
        let folders = [target] + (inner.count == 1 ? inner : [])
        guard let found = folders.first(where: { files.fileExists(atPath: $0.appending(path: "manifest.json").path) }) else {
            throw notExtension
        }
        return found
    }

    private static let notExtension = ExtensionProblem("확장 프로그램이 아닙니다. manifest.json이 든 폴더나 zip을 고르세요.")

    private static let tooBig = ExtensionProblem("확장 프로그램이라기에는 너무 큽니다.")
    private static let limit = 200_000_000

    private static func size(of source: URL) throws -> Int {
        let key = URLResourceKey.fileSizeKey
        var total = try source.resourceValues(forKeys: [key]).fileSize ?? 0
        let all = FileManager.default.enumerator(at: source, includingPropertiesForKeys: [key])
        while let file = all?.nextObject() as? URL { total += try file.resourceValues(forKeys: [key]).fileSize ?? 0 }
        return total
    }

    private static func firstLink(in folder: URL) throws -> String? {
        func isLink(_ file: URL) throws -> Bool { try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true }
        if try isLink(folder) { return folder.lastPathComponent }
        guard let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isSymbolicLinkKey]) else { return nil }
        while let file = all.nextObject() as? URL { if try isLink(file) { return file.lastPathComponent } }
        return nil
    }

    private static func unzip(_ source: URL, to target: URL) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", source.path, target.path]
        process.standardError = FileHandle.nullDevice
        try process.run()
        // 작은 zip도 풀면 디스크를 채울 만큼 커질 수 있다. 적힌 크기는 믿을 수 없어 푸는 동안 잰다.
        while process.isRunning {
            usleep(20_000)
            if (try? size(of: target)) ?? 0 >= limit { process.terminate() }
        }
        guard try size(of: target) < limit else { throw tooBig }
        guard process.terminationStatus == 0 else { throw ExtensionProblem("압축을 풀 수 없습니다. zip 파일인지 확인하세요.") }
    }

    /// 사용자가 알아야 할 권한. 자기 설정 저장처럼 해가 없는 것은 뺀다.
    @MainActor
    static func access(_ found: WKWebExtension) -> [String] {
        let patterns = found.allRequestedMatchPatterns
        var lines: [String] = []
        if patterns.contains(where: { $0.matchesAllHosts || $0.matchesAllURLs }) {
            lines.append("모든 웹사이트의 내용을 읽고 바꾸기. 입력하는 비밀번호도 볼 수 있습니다")
        } else if !patterns.isEmpty {
            lines.append("이 사이트의 내용을 읽고 바꾸기: " + patterns.map(\.string).sorted().joined(separator: ", "))
        }
        let known: [(WKWebExtension.Permission, String)] = [
            (.cookies, "쿠키 읽고 바꾸기. 로그인 상태를 가져갈 수 있습니다"),
            (.tabs, "열린 탭의 주소와 제목 보기"),
            (.webNavigation, "어떤 페이지를 여는지 알기"),
            (.webRequest, "페이지가 보내는 요청 보기"),
            (.declarativeNetRequest, "광고 같은 요청 막기"),
            (.declarativeNetRequestWithHostAccess, "허용한 사이트의 요청을 막거나 바꾸기"),
            (.declarativeNetRequestFeedback, "막은 요청의 주소 보기"),
            (.activeTab, "버튼을 누른 탭의 내용을 읽고 바꾸기"),
            (.scripting, "허용한 사이트에서 스크립트 실행하기"),
            (.clipboardWrite, "클립보드에 쓰기"),
        ]
        let asked = permissions(found), harmless: Set<WKWebExtension.Permission> = [.storage, .unlimitedStorage, .alarms, .contextMenus, .menus]
        lines += known.filter { asked.contains($0.0) }.map(\.1)
        // 모르는 권한도 감추지 않는다.
        lines += asked.subtracting(harmless).subtracting(known.map(\.0)).map { "그 밖의 권한: \($0.rawValue)" }.sorted()
        return lines
    }

    /// 추가할 때 주는 권한. `access`가 보여주는 것과 같아야 한다. 다른 앱과 통신하는 권한은 주지 않는다.
    @MainActor
    static func permissions(_ found: WKWebExtension) -> Set<WKWebExtension.Permission> {
        found.requestedPermissions.subtracting([.nativeMessaging])
    }
}
