import AppKit
import Observation
import WiProtocol

/// AI 앱의 설정에 이 브라우저를 등록한다. 사용자가 버튼을 눌렀을 때만, 백업한 뒤 바꾼다.
@MainActor @Observable
final class Connections {
    enum Client: String, CaseIterable, Identifiable {
        case desktop = "Claude Desktop", code = "Claude Code", codex = "Codex"
        var id: String { rawValue }
        var file: String {
            switch self {
            case .desktop: "Library/Application Support/Claude/claude_desktop_config.json"
            case .code: ".claude.json"
            case .codex: ".codex/config.toml"
            }
        }
        /// 설정 파일이 없어도 이 폴더가 있으면 설치한 것으로 본다. Claude Code는 파일로만 안다.
        var folder: String? {
            switch self {
            case .desktop: "Library/Application Support/Claude"
            case .code: nil
            case .codex: ".codex"
            }
        }
        var after: String {
            switch self {
            case .desktop: "Claude Desktop을 완전히 종료했다가 다시 여세요."
            case .code: "새로 여는 Claude Code부터 쓸 수 있습니다."
            case .codex: "새로 여는 Codex부터 쓸 수 있습니다."
            }
        }
    }
    enum Status: Equatable { case missing, off, on, moved(String) }

    static let name = "wi-browser"
    private(set) var status: [Client: Status] = [:]
    private(set) var messages: [Client: String] = [:]
    @ObservationIgnored private let home: URL
    @ObservationIgnored let bridge: String

    init(paths: AppPaths, bridge: String = Bundle.main.bundleURL.appending(path: "Contents/MacOS/wi-mcp").path) {
        home = URL(filePath: paths.home, directoryHint: .isDirectory)
        self.bridge = bridge
        refresh()
    }

    /// 링크로 관리하는 설정이면 링크가 아니라 실제 파일을 바꾼다.
    func file(_ client: Client) -> URL { home.appending(path: client.file).resolvingSymlinksInPath() }

    func refresh() { for client in Client.allCases { status[client] = read(client) } }

    private func read(_ client: Client) -> Status {
        guard let text = try? String(contentsOf: file(client), encoding: .utf8) else {
            let installed = client.folder.map { FileManager.default.fileExists(atPath: home.appending(path: $0).path) }
            return installed == true ? .off : .missing
        }
        let command = client == .codex
            ? ConfigText.tomlCommand(text, name: Self.name) : ConfigText.jsonCommand(text, servers: "mcpServers", name: Self.name)
        return command.map { $0 == bridge ? .on : .moved($0) } ?? .off
    }

    func connect(_ client: Client) {
        change(client) {
            // 내려받은 자리에서 바로 열면 macOS가 임시 경로에서 실행한다. 그 경로는 곧 사라진다.
            guard FileManager.default.isExecutableFile(atPath: bridge), !bridge.contains("/AppTranslocation/") else {
                throw ToolError("bad_app", "앱을 응용 프로그램 폴더로 옮긴 뒤 다시 여세요.")
            }
            return bridge
        }
    }

    /// 백업을 통째로 덮어쓰지 않고 우리 항목만 뺀다. 그 뒤에 바뀐 다른 설정을 잃지 않기 위해서다.
    func disconnect(_ client: Client) { change(client) { nil } }

    private func change(_ client: Client, _ command: () throws -> String?) {
        do {
            let command = try command()
            let file = file(client)
            let old = try? Data(contentsOf: file)
            if old == nil, FileManager.default.fileExists(atPath: file.path) {
                throw ToolError("bad_config", "설정 파일을 읽지 못했습니다.")
            }
            guard let text = String(data: old ?? Data(), encoding: .utf8) else {
                throw ToolError("bad_config", "설정 파일의 형식을 이해하지 못해 바꾸지 않았습니다.")
            }
            let new = switch client {
            case .codex: try ConfigText.toml(text, name: Self.name, command: command)
            case .code, .desktop:
                try ConfigText.json(text, servers: "mcpServers", name: Self.name, value: command.map {
                    client == .code
                        ? "{ \"type\": \"stdio\", \"command\": \(ConfigText.quoted($0)), \"args\": [], \"env\": {} }"
                        : "{ \"command\": \(ConfigText.quoted($0)), \"args\": [] }"
                })
            }
            var backup: URL?
            if let old { backup = try save(old, beside: file) }
            // 고치는 사이 그 앱이 설정을 바꿨으면 덮어쓰지 않는다.
            guard (try? Data(contentsOf: file)) == old else {
                throw ToolError("changed", "그 앱이 방금 설정을 바꿨습니다. 다시 시도하세요.")
            }
            try replace(file, with: Data(new.utf8))
            messages[client] = (command == nil ? "연결을 해제했습니다. " : "연결했습니다. ") + client.after
                + (backup.map { "\n백업: \($0.path.replacingOccurrences(of: home.path, with: "~"))" } ?? "")
        } catch {
            messages[client] = (error as? ToolError)?.message ?? error.localizedDescription
        }
        refresh()
    }

    private func save(_ data: Data, beside file: URL) throws -> URL {
        let time = Date.now.formatted(.verbatim(
            "\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)",
            locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: Calendar(identifier: .gregorian)))
        var backup = file.appendingPathExtension("wi-backup-\(time)")
        var count = 2
        while FileManager.default.fileExists(atPath: backup.path) {
            backup = file.appendingPathExtension("wi-backup-\(time)-\(count)")
            count += 1
        }
        try write(data, to: backup, mode: 0o600)
        return backup
    }

    private func replace(_ file: URL, with data: Data) throws {
        let mode = (try? FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions]) as? Int ?? 0o600
        let temporary = file.deletingLastPathComponent().appending(path: ".wi-\(UUID().uuidString)")
        try write(data, to: temporary, mode: mode)
        guard rename(temporary.path, file.path) == 0 else {
            try? FileManager.default.removeItem(at: temporary)
            throw ToolError("write_failed", "설정 파일을 저장하지 못했습니다.")
        }
    }

    /// 설정에는 키와 토큰이 들어 있을 수 있어, 처음부터 정한 권한으로 만든다.
    private func write(_ data: Data, to url: URL, mode: Int) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: mode]) else {
            throw ToolError("write_failed", "파일을 저장하지 못했습니다: \(url.lastPathComponent)")
        }
    }
}
