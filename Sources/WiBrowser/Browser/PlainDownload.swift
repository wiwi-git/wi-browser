import Foundation

/// 앱이 스스로 받는 공개 파일. 쿠키나 앱, 사용자의 정보를 보내지 않는다.
enum PlainDownload {
    struct Refused: LocalizedError { var errorDescription: String? { "서버가 파일을 주지 않았습니다." } }

    @concurrent
    static func fetch(_ source: URL) async throws -> Data {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: source, timeoutInterval: 60)
        request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url?.scheme == "https", data.count < 20_000_000 else { throw Refused() }
        return data
    }
}
