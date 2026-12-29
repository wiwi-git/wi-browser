import Darwin
import Foundation

public enum ControlSocket {
    /// `WI_BROWSER_SOCKET`은 테스트에서 별도 경로를 쓸 때만 지정한다.
    public static var path: String {
        ProcessInfo.processInfo.environment["WI_BROWSER_SOCKET"]
            ?? NSHomeDirectory() + "/Library/Application Support/WiBrowser/control.sock"
    }

    public static func connect() throws -> LineSocket {
        let fd = try makeSocket()
        let result = try withAddress(path) { Darwin.connect(fd, $0, $1) }
        guard result == 0 else {
            close(fd)
            throw ToolError("app_not_running", "wi-browser 앱이 꺼져 있습니다. 사용자에게 실행을 요청하세요.")
        }
        return LineSocket(fd: fd)
    }

    /// 본인만 접근할 수 있는 소켓을 연다. 다른 인스턴스가 쓰고 있으면 실패한다.
    public static func listen() throws -> Int32 {
        if let existing = try? connect() {
            existing.shutdown()
            throw ToolError("already_running", "wi-browser가 이미 실행 중입니다.")
        }
        let directory = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        unlink(path)
        let fd = try makeSocket()
        let oldMask = umask(0o177)
        let bound = try withAddress(path) { Darwin.bind(fd, $0, $1) }
        umask(oldMask)
        guard bound == 0, Darwin.listen(fd, 8) == 0 else {
            let reason = String(cString: strerror(errno))
            close(fd)
            throw ToolError("socket_failed", "소켓을 열지 못했습니다: \(reason)")
        }
        return fd
    }

    private static func makeSocket() throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ToolError("socket_failed", String(cString: strerror(errno))) }
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        return fd
    }

    private static func withAddress(
        _ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32
    ) throws -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            throw ToolError("socket_path_too_long", "소켓 경로가 너무 깁니다(\(bytes.count)바이트): \(path)")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                body($0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }
}

/// 줄 단위로 읽고 쓰는 블로킹 소켓. 한 스레드에서만 쓴다.
public final class LineSocket: @unchecked Sendable {
    private let fd: Int32
    private var buffer = Data()
    private static let maxLine = 4 * 1024 * 1024

    public init(fd: Int32) { self.fd = fd }
    deinit { close(fd) }

    public func shutdown() { Darwin.shutdown(fd, SHUT_RDWR) }

    public func readLine() -> Data? {
        while true {
            if let end = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[buffer.startIndex..<end])
                buffer = Data(buffer[buffer.index(after: end)...])
                return line
            }
            guard buffer.count < Self.maxLine else { return nil }
            var chunk = [UInt8](repeating: 0, count: 65536)
            let count = read(fd, &chunk, chunk.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return nil }
            buffer.append(contentsOf: chunk[0..<count])
        }
    }

    public func send<T: Encodable>(_ value: T) throws {
        var data = try JSONEncoder().encode(value)
        data.append(0x0A)
        try data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let count = write(fd, raw.baseAddress! + offset, raw.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw ToolError("disconnected", "앱과 연결이 끊겼습니다.") }
                offset += count
            }
        }
    }
}
