import CryptoKit
import Foundation
import Security

/// 사용자가 위험을 알고 허용한 인증서. 앱을 끄면 잊는다.
/// 인증서 자체를 기억하므로, 같은 주소라도 다른 인증서가 오면 다시 막는다.
@MainActor
final class CertificateExceptions {
    struct Entry: Hashable {
        let host: String
        let fingerprint: String
    }
    private var allowed: Set<Entry> = []

    func allow(_ entry: Entry) { allowed.insert(entry) }
    func contains(_ entry: Entry?) -> Bool { entry.map(allowed.contains) ?? false }

    static func entry(host: String, trust: SecTrust?) -> Entry? {
        guard let trust, let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first else { return nil }
        let digest = SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
        return Entry(host: host.lowercased(), fingerprint: digest.map { String(format: "%02x", $0) }.joined())
    }

    /// 접속 오류가 인증서 문제면 허용할 수 있는 항목을 돌려준다.
    static func entry(from error: NSError) -> Entry? {
        let codes = [
            NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateUntrusted,
            NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid,
        ]
        guard error.domain == NSURLErrorDomain, codes.contains(error.code),
            let host = (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.host(),
            let value = error.userInfo[NSURLErrorFailingURLPeerTrustErrorKey]
        else { return nil }
        let object = value as CFTypeRef
        guard CFGetTypeID(object) == SecTrustGetTypeID() else { return nil }
        return entry(host: host, trust: (object as! SecTrust))
    }
}
