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
                Button("다시 시도") {
                    browser.store.select(tab)
                    browser.reload()
                }.keyboardShortcut(tab === browser.store.selected ? .defaultAction : nil)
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
        .onAppear { Announcer.say("\(tab.blockedCertificate == nil ? "페이지를 열 수 없습니다" : "연결이 안전하지 않습니다"). \(message)") }
    }
}

/// 사기나 악성코드로 신고된 사이트. WebKit의 경고는 돌아갈 곳이 없으면 그 사이트를 그대로 보여주므로 대신 덮는다.
struct UnsafePage: View {
    let page: Page
    /// 나눠 볼 때 고르지 않은 쪽은 Return을 받지 않는다.
    let isSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "exclamationmark.octagon.fill").font(.system(size: 34)).foregroundStyle(.red)
            Text("위험한 사이트로 신고되었습니다").font(.title2.bold())
            Text("\(page.host)은(는) 비밀번호나 카드 정보를 빼내거나 악성 프로그램을 설치하게 할 수 있습니다. AI도 이 페이지를 읽거나 조작하지 못합니다.")
            Button("안전한 페이지로 돌아가기") { page.leaveUnsafe() }.keyboardShortcut(isSelected ? .defaultAction : nil)
        }
        .frame(maxWidth: 520, alignment: .leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .onAppear { Announcer.say("위험한 사이트로 신고되었습니다") }
    }
}
