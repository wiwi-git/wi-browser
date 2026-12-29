import Foundation
import WebKit

/// 사용자가 고른 확장을 앱의 폴더로 복사하고, 무엇에 접근하는지 읽는다.
enum ExtensionPackage {
    struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    /// 복사한 뒤 `manifest.json`이 있는 폴더를 돌려준다. 압축 안에 폴더가 한 겹 더 있는 경우가 많다.
    @concurrent
    static func copy(_ source: URL, to target: URL) async throws -> URL {
        let files = FileManager.default
        var isFolder: ObjCBool = false
        guard files.fileExists(atPath: source.path, isDirectory: &isFolder) else { throw Problem("파일이 없습니다.") }
        if isFolder.boolValue { try files.copyItem(at: source, to: target) } else { try unzip(source, to: target) }

        // 확장 밖의 파일을 가리키는 링크로 사용자의 파일을 읽지 못하게 한다.
        if let link = try firstLink(in: target) { throw Problem("다른 파일을 가리키는 링크가 들어 있어 추가할 수 없습니다: \(link)") }
        let inner = try files.contentsOfDirectory(at: target, includingPropertiesForKeys: nil).filter { $0.lastPathComponent != "__MACOSX" }
        let folders = [target] + (inner.count == 1 ? inner : [])
        guard let found = folders.first(where: { files.fileExists(atPath: $0.appending(path: "manifest.json").path) }) else {
            throw Problem("확장 프로그램이 아닙니다. manifest.json이 든 폴더나 zip을 고르세요.")
        }
        return found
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
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Problem("압축을 풀 수 없습니다. zip 파일인지 확인하세요.") }
    }

    /// 사용자가 알아야 할 권한. 자기 설정 저장처럼 해가 없는 것은 뺀다.
    @MainActor
    static func access(_ found: WKWebExtension) -> [String] {
        let patterns = found.allRequestedMatchPatterns
        var lines: [String] = []
        if patterns.contains(where: { $0.matchesAllHosts || $0.matchesAllURLs }) {
            lines.append("모든 웹사이트의 내용을 읽고 바꾸기. 입력하는 비밀번호도 볼 수 있습니다")
        } else if !patterns.isEmpty {
            let names = patterns.map(\.string).sorted()
            lines.append("이 사이트의 내용을 읽고 바꾸기: " + names.prefix(8).joined(separator: ", ") + (names.count > 8 ? " 외 \(names.count - 8)개" : ""))
        }
        let known: [(WKWebExtension.Permission, String)] = [
            (.cookies, "쿠키 읽고 바꾸기. 로그인 상태를 가져갈 수 있습니다"),
            (.tabs, "열린 탭의 주소와 제목 보기"),
            (.webNavigation, "어떤 페이지를 여는지 알기"),
            (.webRequest, "페이지가 보내는 요청 보기"),
            (.declarativeNetRequest, "광고 같은 요청 막기"),
            (.clipboardWrite, "클립보드에 쓰기"),
        ]
        return lines + known.filter { found.requestedPermissions.contains($0.0) }.map(\.1)
    }
}
