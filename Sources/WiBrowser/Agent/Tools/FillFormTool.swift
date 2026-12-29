import WiProtocol

enum FillFormTool: Tool {
    static let name = "fill_form"

    private enum Step { case write(String), choose(String), check(Bool) }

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
            steps.append((ref, try await plan(field, ref, in: tab)))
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
        return try await call.changes(in: tab, since: before)
    }

    private static func plan(_ field: ToolArguments.Field, _ ref: ElementRef, in tab: Tab) async throws -> Step {
        let spot = try await PageReader.locate(ref, in: tab.page).spot
        try PolicyGate.checkTyping(secret: spot.secret == true)
        if spot.disabled == true { throw ToolError("disabled", "지금은 바꿀 수 없는 칸입니다: \(field.ref)") }
        if spot.tag == "select" { return .choose(field.value) }
        if spot.editable == true { return .write(field.value) }
        if spot.tag == "input", let type = spot.type, ["checkbox", "radio"].contains(type) {
            guard let wanted = Bool(field.value), wanted || type == "checkbox" else {
                throw ToolError("bad_arguments", "\(field.ref)의 value는 \(type == "radio" ? "true" : "true나 false")여야 합니다.")
            }
            return .check(wanted)
        }
        throw ToolError("not_editable", "채울 수 있는 칸이 아닙니다: \(field.ref)")
    }

    private static func fill(_ ref: ElementRef, _ step: Step, in tab: Tab, _ call: ToolCall) async throws {
        switch step {
        case .write(let text): try await call.write(text, into: ref, in: tab)
        case .choose(let option): try await call.choose(option, from: ref, in: tab)
        case .check(let wanted):
            // 앞 칸을 채우면서 페이지가 스스로 바꿨을 수 있으므로 지금 상태를 본다.
            if try await PageReader.locate(ref, in: tab.page).spot.checked == wanted { return }
            let permit = try await call.authorize(tab) { try await PageReader.intent(of: ref, in: tab.page) }
            try await call.perform(on: tab) { try await call.press(ref, with: permit) }
        }
    }
}
