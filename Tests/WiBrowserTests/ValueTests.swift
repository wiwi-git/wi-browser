import AppKit
import Foundation
import Testing
import WebKit
import WiProtocol

@testable import WiBrowser

// 창 없이 확인하는 값.

@Test func 위험한_동작을_가려낸다() {
    func button(_ name: String, hint: String = "") -> Risk? { Risk.of(Intent(tag: "button", role: "버튼", name: name, hint: hint)) }
    func link(_ name: String, _ href: String) -> Risk? { Risk.of(Intent(tag: "a", role: "링크", name: name, href: href)) }
    #expect(button("35,000원 결제하기") == .pay)
    #expect(button("Place order") == .pay)
    #expect(button("댓글 등록") == .send)
    #expect(button("Send") == .send)
    #expect(button("계정 탈퇴") == .delete)
    #expect(button("", hint: "btn delete row") == .delete)
    #expect(button("모두 동의") == .consent)
    for name in ["주문 내역", "댓글 보기", "다음", "검색", "로그인", "Sender info", "View order", "Reorder"] { #expect(button(name) == nil, "\(name)") }
    #expect(link("결제하기", "https://a.com/x") == .pay)
    #expect(link("계속", "https://a.com/account/delete?confirm=1") == .delete)
    #expect(link("정부, 재난지원금 송금 시작", "https://news.com/1") == nil)
    #expect(link("How to delete a branch", "https://a.com/docs/delete-branch") == nil)
    #expect(Risk.of(Intent(tag: "input", name: "메시지", editable: true), .key("Enter")) == .send)
    #expect(Risk.of(Intent(tag: "textarea", editable: true, multiline: true, search: true), .key("Enter")) == nil)
    #expect(Risk.of(Intent(tag: "body"), .key("cmd+Backspace")) == .delete)
    #expect(Risk.of(Intent(tag: "input", name: "이름", editable: true), .key("Backspace")) == nil)
}

@Test @MainActor func 키_이름을_해석한다() throws {
    #expect(try InputDriver.parseKey("Shift+Tab").flags.contains(.shift))
    #expect(throws: ToolError.self) { try InputDriver.parseKey("a") }
    #expect(throws: ToolError.self) { try InputDriver.parseKey("Hyper+Enter") }
}

@MainActor @Test func 주소와_검색어를_구분한다() {
    #expect(AddressInput.url(from: " naver.com ")?.absoluteString == "https://naver.com")
    #expect(AddressInput.url(from: "localhost:3000/a")?.absoluteString == "http://localhost:3000/a")
    #expect(AddressInput.url(from: "http://a.kr")?.absoluteString == "http://a.kr")
    #expect(AddressInput.url(from: "맥북 가격")?.host() == "www.google.com")
    #expect(AddressInput.url(from: "swift")?.query() == "q=swift")
    #expect(AddressInput.url(from: "file:///etc/hosts") == nil)
    #expect(AddressInput.url(from: "") == nil)
}

@MainActor @Test func 받는_파일의_경로를_벗어나지_않는다() {
    let folder = URL(filePath: "/tmp/none", directoryHint: .isDirectory)
    #expect(Downloads.destination(for: "../../.ssh/key", in: folder).deletingLastPathComponent().path == "/tmp/none")
    #expect(Downloads.destination(for: "..", in: folder).lastPathComponent == "download")
}
