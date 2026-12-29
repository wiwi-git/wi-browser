import Darwin
import Foundation

public enum ControlSocket {
    public static var path: String { AppPaths().socket }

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
        try AppPaths().prepare()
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

    /// 연결한 프로그램을 실행한 프로그램의 경로. 브리지를 띄운 AI 앱을 사용자에게 보여줄 때 쓴다.
    public var peerParent: String? {
        var pid = pid_t(), size = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0 else { return nil }
        var info = proc_bsdinfo()
        let length = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, length) == length else { return nil }
        var path = [UInt8](repeating: 0, count: 4096)
        let count = proc_pidpath(pid_t(info.pbi_ppid), &path, UInt32(path.count))
        return count > 0 ? String(decoding: path[0..<Int(count)], as: UTF8.self) : nil
    }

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
