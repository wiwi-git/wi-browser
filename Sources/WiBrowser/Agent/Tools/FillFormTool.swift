import WiProtocol

enum FillFormTool: Tool {
    static let name = "fill_form"

    private enum Step {
        case write(String), choose(String), check(Bool)
        var isChoice: Bool { if case .choose = self { true } else { false } }
    }

    static func run(_ call: ToolCall) async throws -> ToolOutput {
        let tab = try call.tab(), fields = call.arguments.fields("fields")
        guard (1...50).contains(fields.count) else {
            throw ToolError("bad_arguments", "fields에 채울 칸을 1개에서 50개까지 넣으세요.")
        }
        call.note("\(fields.count)칸")
        // 채울 수 없는 칸이 있으면 하나도 바꾸지 않고 알린다.
        var steps: [(ref: ElementRef, step: Step)] = []
        for field in fields {
            let ref = try call.ref(field.ref)
            do {
                let follows = steps.contains { $0.step.isChoice }
                steps.append((ref, try await plan(field, ref, follows: follows, in: tab, call)))
            } catch let error as ToolError {
                throw ToolError(error.code, "\(field.ref) 때문에 아무 칸도 채우지 않았습니다. \(error.message)")
            }
        }
        let before = tab.page.lastSnapshot
        for (index, item) in steps.enumerated() {
            do {
                try await fill(item.ref, item.step, in: tab, call)
            } catch let error as ToolError {
                let done = index == 0 ? "아무 칸도 채우지 않았습니다." : "앞의 \(index)칸은 이미 채웠습니다."
                throw ToolError(error.code, "\(fields[index].ref)에서 멈췄습니다. \(done) \(error.message)")
            }
        }
        // 앞 칸 때문에 목록이 늦게 새로 만들어지면 골라 둔 것이 풀린다.
        for (index, item) in steps.enumerated().dropFirst() {
            guard case .choose(let option) = item.step, steps[..<index].contains(where: { $0.step.isChoice }) else { continue }
            guard (try? await PageReader.checkOption(option, item.ref, in: tab.page)) == true else {
                throw ToolError("not_changed", "모든 칸을 채웠지만 \(fields[index].ref)의 선택이 풀렸습니다. snapshot으로 확인하고 다시 고르세요.")
            }
        }
        return try await call.changes(in: tab, since: before)
    }

    private static func plan(_ field: ToolArguments.Field, _ ref: ElementRef, follows: Bool, in tab: Tab, _ call: ToolCall) async throws -> Step {
        guard let value = field.value else {
            throw ToolError("bad_arguments", "\(field.ref)의 value가 없습니다. 글, 드롭다운의 항목 이름, true나 false를 넣으세요.")
        }
        let spot = try await PageReader.locate(ref, in: tab.page).spot
        try PolicyGate.checkTyping(secret: spot.secret == true)
        // 앞의 드롭다운을 골라야 항목이 생기는 드롭다운은 채울 때 확인한다. 예: 시/도와 시/군/구.
        if spot.tag == "select", follows { return .choose(value) }
        if spot.disabled == true { throw ToolError("disabled", "지금은 바꿀 수 없는 칸입니다: \(field.ref)") }
        if spot.tag == "select" {
            try await PageReader.checkOption(value, ref, in: tab.page)
            return .choose(value)
        }
        if spot.tag == "input", let type = spot.type, ["checkbox", "radio"].contains(type) {
            guard let wanted = Bool(value), wanted || type == "checkbox" else {
                throw ToolError("bad_arguments", "\(field.ref)의 value는 \(type == "radio" ? "true" : "true나 false")여야 합니다.")
            }
            return .check(wanted)
        }
        try call.checkWritable(spot)
        return .write(value)
    }

    private static func fill(_ ref: ElementRef, _ step: Step, in tab: Tab, _ call: ToolCall) async throws {
        switch step {
        case .write(let text): try await call.write(text, into: ref, in: tab)
        case .choose(let option):
            // 앞 칸을 고른 뒤 항목을 서버에서 받아 오기도 한다.
            for _ in 0..<15 where (try? await PageReader.checkOption(option, ref, in: tab.page)) == nil {
                try await Task.sleep(for: .milliseconds(200))
            }
            try await call.choose(option, from: ref, in: tab)
        case .check(let wanted):
            // 앞 칸을 채우면서 페이지가 스스로 바꿨을 수 있으므로 지금 상태를 본다.
            if try await PageReader.locate(ref, in: tab.page).spot.checked == wanted { return }
            let permit = try await call.authorize(tab) { try await PageReader.intent(of: ref, in: tab.page) }
            try await call.perform(on: tab) { try await call.press(ref, with: permit) }
            guard try await PageReader.locate(ref, in: tab.page).spot.checked == wanted else {
                throw ToolError("not_changed", "눌렀지만 체크 상태가 바뀌지 않았습니다. snapshot으로 확인하세요.")
            }
        }
    }
}
