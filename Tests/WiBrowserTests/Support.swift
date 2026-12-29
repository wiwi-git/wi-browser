import Foundation
import Network
import Testing
import WebKit

@testable import WiBrowser

/// 정해 둔 응답만 주는 작은 HTTP 서버.
final class TestServer: Sendable {
    let listener: NWListener
    init(_ pages: [String: (headers: String, body: String)], delay: Double = 0) async throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                let request = String(decoding: data ?? Data(), as: UTF8.self)
                let path = String(request.split(separator: " ").dropFirst().first ?? "/")
                var page = pages[path] ?? pages[String(path.prefix { $0 != "?" })]
                // /private는 kim:pass 로그인이 필요하다.
                if path == "/private" {
                    page = request.contains("Basic a2ltOnBhc3M=") ? (html, "<title>로그인됨</title>") : nil
                }
                // 받은 쿠키를 돌려줘 프로필이 나뉘었는지 확인할 수 있게 한다.
                let cookie = request.split(separator: "\r\n").first { $0.lowercased().hasPrefix("cookie:") } ?? "cookie: 없음"
                let body = (page?.body ?? "없음").replacingOccurrences(of: "{{cookie}}", with: cookie)
                let head = "HTTP/1.1 \(page != nil ? 200 : path == "/private" ? 401 : 404) OK\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\(page == nil && path == "/private" ? "WWW-Authenticate: Basic realm=\"test\"\r\n" : "")\(page?.headers ?? "Content-Type: text/html; charset=utf-8")\r\n\r\n"
                DispatchQueue.global().asyncAfter(deadline: .now() + delay) {
                    connection.send(content: Data((head + body).utf8), completion: .contentProcessed { _ in connection.cancel() })
                }
            }
        }
        listener.start(queue: .global())
        while listener.port == nil || listener.port == .any { try await Task.sleep(for: .milliseconds(10)) }
    }
    func url(_ path: String) -> URL { URL(string: "http://127.0.0.1:\(listener.port!.rawValue)\(path)")! }
    deinit { listener.cancel() }
}

@MainActor
func eventually(_ what: Comment, seconds: Double = 8, at location: SourceLocation = #_sourceLocation, _ condition: () -> Bool) async {
    let end = Date.now.addingTimeInterval(seconds)
    while !condition(), Date.now < end { try? await Task.sleep(for: .milliseconds(50)) }
    #expect(condition(), what, sourceLocation: location)
}

let html = "Content-Type: text/html; charset=utf-8"

/// 사용자가 직접 누르는 것을 흉내 낸다.
struct UserPermit: InputPermit { let webView: WKWebView }
