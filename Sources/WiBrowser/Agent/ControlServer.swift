import Darwin
import Foundation
import WiProtocol

/// Unix 소켓으로 브리지의 연결을 받는다. 연결마다 스레드 하나, 요청은 순서대로 처리한다.
final class ControlServer: Sendable {
    private let router: ToolRouter

    /// 탭을 복원하기 전에 온 요청은 끝날 때까지 기다린다.
    private let ready: Task<Void, Never>

    init(router: ToolRouter, ready: Task<Void, Never>) {
        self.router = router
        self.ready = ready
    }

    func start() throws {
        let listener = try ControlSocket.listen()
        Thread.detachNewThread { [router, ready] in
            var count = 0
            while true {
                let fd = accept(listener, nil, nil)
                if fd < 0 { if errno == EINTR { continue } else { return } }
                var uid = uid_t(), gid = gid_t()
                guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else { close(fd); continue }
                var on: Int32 = 1
                setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                count += 1
                let id = count
                let socket = LineSocket(fd: fd)
                Thread.detachNewThread { Self.serve(socket, id: id, router: router, ready: ready) }
            }
        }
    }

    private static func serve(_ socket: LineSocket, id: Int, router: ToolRouter, ready: Task<Void, Never>) {
        let program = socket.peerParent ?? ""
        let session = DispatchQueue.main.sync {
            MainActor.assumeIsolated {
                let session = Session(id: id)
                session.program = program
                return session
            }
        }
        defer { DispatchQueue.main.async { MainActor.assumeIsolated { router.end(session) } } }
        while let line = socket.readLine() {
            let done = DispatchSemaphore(value: 0)
            Task { @MainActor in
                defer { done.signal() }
                guard let request = try? JSONDecoder().decode(ToolRequest.self, from: line) else {
                    try? socket.send(ToolResponse(id: 0, text: "bad_request: 요청을 읽지 못했습니다.", isError: true))
                    return
                }
                await ready.value
                try? socket.send(await router.handle(request, session: session))
            }
            done.wait()
        }
    }
}
