import Foundation

/// 그림을 보고 답하는 AI. 시험에서는 가짜로 바꿔 끼운다.
protocol PictureModel: Sendable {
    /// 답을 조각조각 돌려준다. 받기를 그만두면 AI도 멈춘다.
    func answer(picture: Data, instructions: String, question: String) -> AsyncThrowingStream<String, any Error>
}

struct PictureModelProblem: LocalizedError, Equatable {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// 이 맥에 깔려 로그인된 Claude Code에게 묻는다. 앱은 API 키를 갖지 않는다.
struct ClaudeCode: PictureModel {
    var places = [NSHomeDirectory() + "/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
    var limit = Duration.seconds(90)

    /// 도구를 하나도 주지 않는다. 그림 속 글이 무엇을 시켜도 할 수 있는 일이 없다.
    /// 사용자의 설정, 훅, MCP 서버를 읽지 않고 대화를 남기지 않는다.
    static func arguments(_ instructions: String) -> [String] {
        ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
         "--tools", "", "--strict-mcp-config", "--setting-sources", "", "--disable-slash-commands", "--no-session-persistence",
         "--model", "sonnet", "--system-prompt", instructions]
    }

    func answer(picture: Data, instructions: String, question: String) -> AsyncThrowingStream<String, any Error> {
        AsyncThrowingStream { stream in
            guard let program = places.first(where: FileManager.default.isExecutableFile) else {
                return stream.finish(throwing: PictureModelProblem("화면 설명에는 Claude Code가 필요합니다. 설치하고 로그인한 뒤 다시 해 보세요."))
            }
            let process = Process(), input = Pipe(), output = Pipe()
            process.executableURL = URL(filePath: program)
            process.arguments = Self.arguments(instructions)
            process.currentDirectoryURL = FileManager.default.temporaryDirectory
            process.environment = [
                "HOME": NSHomeDirectory(), "USER": NSUserName(), "TMPDIR": NSTemporaryDirectory(),
                "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "ko_KR.UTF-8", "DISABLE_AUTOUPDATER": "1",
            ]
            process.standardInput = input
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            // 그쪽이 먼저 끝나도 앱이 신호를 받아 죽지 않게 한다.
            _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            do { try process.run() } catch {
                return stream.finish(throwing: PictureModelProblem("Claude Code를 실행하지 못했습니다."))
            }
            let message = Self.message(picture: picture, question: question)
            // 그림은 파이프보다 커서 다 쓸 때까지 막힌다. 읽기와 따로 한다. 디스크에는 쓰지 않는다.
            DispatchQueue.global().async {
                try? input.fileHandleForWriting.write(contentsOf: message)
                try? input.fileHandleForWriting.close()
            }
            let timer = Task {
                try await Task.sleep(for: limit)
                stream.finish(throwing: PictureModelProblem("Claude가 제때 답하지 않았습니다. 다시 해 보세요."))
            }
            let reading = Task {
                do {
                    for try await line in output.fileHandleForReading.bytes.lines {
                        switch Self.read(line) {
                        case .text(let text): stream.yield(text)
                        case .end: return stream.finish()
                        case .failed(let problem): return stream.finish(throwing: problem)
                        case nil: continue
                        }
                    }
                    stream.finish(throwing: PictureModelProblem("Claude가 답을 끝내지 못했습니다. 다시 해 보세요."))
                } catch { stream.finish(throwing: error) }
            }
            stream.onTermination = { _ in
                timer.cancel()
                reading.cancel()
                if process.isRunning { process.terminate() }
            }
        }
    }

    static func message(picture: Data, question: String) -> Data {
        let content: [[String: Any]] = [
            ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": picture.base64EncodedString()]],
            ["type": "text", "text": question],
        ]
        let message: [String: Any] = ["type": "user", "message": ["role": "user", "content": content]]
        return ((try? JSONSerialization.data(withJSONObject: message)) ?? Data()) + Data("\n".utf8)
    }

    enum Event: Equatable { case text(String), end, failed(PictureModelProblem) }

    static func read(_ line: String) -> Event? {
        guard let line = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return nil }
        switch line["type"] as? String {
        case "stream_event":
            let delta = (line["event"] as? [String: Any])?["delta"] as? [String: Any]
            return (delta?["text"] as? String).map(Event.text)
        case "result":
            guard line["is_error"] as? Bool == true else { return .end }
            let reason = line["result"] as? String ?? ""
            return .failed(PictureModelProblem(
                reason.localizedCaseInsensitiveContains("login")
                    ? "Claude Code에 로그인되어 있지 않습니다. 터미널에서 claude를 실행해 로그인하세요."
                    : "Claude가 답하지 못했습니다. \(reason.prefix(160))"))
        default: return nil
        }
    }
}
