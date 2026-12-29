import SwiftUI

struct ErrorPage: View {
    let browser: BrowserWindow
    let tab: Tab
    let message: String
    @State private var showsDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: tab.blockedCertificate == nil ? "exclamationmark.triangle" : "lock.trianglebadge.exclamationmark")
                .font(.system(size: 34)).foregroundStyle(tab.blockedCertificate == nil ? .orange : .red)
            Text(tab.blockedCertificate == nil ? "페이지를 열 수 없습니다" : "연결이 안전하지 않습니다").font(.title2.bold())
            if let certificate = tab.blockedCertificate {
                Text("\(certificate.host)이(가) 진짜 그 사이트인지 확인할 수 없습니다. 누군가 중간에서 정보를 가로채고 있을 수 있습니다. 비밀번호나 카드 정보를 입력하지 마세요.")
            } else {
                Text(message)
            }
            HStack {
                Button("다시 시도") { browser.reload() }.keyboardShortcut(.defaultAction)
                if tab.blockedCertificate != nil {
                    Button(showsDetails ? "간단히" : "자세히") { showsDetails.toggle() }
                }
            }
            if showsDetails, let certificate = tab.blockedCertificate {
                VStack(alignment: .leading, spacing: 8) {
                    Text(message)
                    Text("인증서 지문(SHA-256): \(certificate.fingerprint)").font(.caption.monospaced()).textSelection(.enabled)
                    Text("내가 만든 개발 서버처럼 믿을 수 있는 경우에만 여세요. 앱을 끌 때까지 이 인증서를 허용합니다.")
                    Button("위험을 알고 열기", role: .destructive) { browser.store.openDespiteCertificate(tab) }
                }.foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: 520, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }
}
