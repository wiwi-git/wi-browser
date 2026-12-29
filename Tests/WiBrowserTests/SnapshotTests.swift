import Foundation
import Testing
import WiProtocol

@testable import WiBrowser

private func frame(_ json: String) throws -> FrameSnapshot {
    try JSONDecoder().decode(FrameSnapshot.self, from: Data(json.utf8))
}

@Test func 프레임을_문서_순서대로_합친다() throws {
    let main = try frame(
        #"{"token":"a","path":[],"items":[{"k":"t","s":"앞","v":true},{"k":"f","i":0,"v":true},{"k":"e","n":2,"r":"버튼","s":"뒤","x":"","v":true}]}"#)
    let child = try frame(#"{"token":"b","path":[0],"items":[{"k":"e","n":1,"r":"버튼","s":"안","x":"","v":true}]}"#)
    let snapshot = Snapshot(main: main, frames: [child], numbers: ["b": 3])
    #expect(snapshot.lines.map(\.text) == ["앞", "프레임 f3", "  [f3e1] 버튼 \"안\"", "[e2] 버튼 \"뒤\""])
}

@Test func 한도를_넘으면_보이는_줄을_먼저_남긴다() {
    let lines = (0..<100).map { Snapshot.Line(text: "줄 \($0)", inView: $0 >= 90) }
    let text = Snapshot.fit(lines, limit: 80)
    #expect(text.contains("줄 95"))
    #expect(text.contains("생략"))
    #expect(!text.contains("줄 50"))
}

@Test func ref를_해석한다() {
    #expect(ElementRef("e12")?.number == 12)
    #expect(ElementRef("f1e2")?.frame == 1)
    #expect(ElementRef("12") == nil)
    #expect(ElementRef("e1; x") == nil)
}

@Test func http가_아닌_주소를_거절한다() throws {
    #expect(try PolicyGate.checkedURL("example.com").absoluteString == "https://example.com")
    #expect(throws: ToolError.self) { try PolicyGate.checkedURL("file:///etc/hosts") }
    #expect(throws: ToolError.self) { try PolicyGate.checkedURL("javascript:alert(1)") }
}
