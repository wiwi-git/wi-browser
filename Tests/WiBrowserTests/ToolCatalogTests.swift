import Testing
import WiProtocol

@testable import WiBrowser

@MainActor @Test func 규격과_도구가_하나씩_짝을_이룬다() {
    #expect(ToolCatalog.all.map(\.name).sorted() == ToolRegistry.all.map { $0.name }.sorted())
    #expect(Set(ToolCatalog.all.map(\.name)).count == ToolCatalog.all.count)
    for spec in ToolCatalog.all {
        #expect(!spec.title.isEmpty && !spec.description.isEmpty)
        #expect(Set(spec.parameters.map(\.name)).count == spec.parameters.count, "\(spec.name)")
    }
}

@Test func 형식이_다른_값은_없는_것으로_본다() {
    let arguments = ToolArguments(["text": .string("5"), "tab": .number(2), "x": .number(1.5), "full": .bool(true)])
    #expect(arguments.string("text") == "5" && arguments.integer("text") == nil)
    #expect(arguments.integer("tab") == 2 && arguments.integer("x") == nil && arguments.number("x") == 1.5)
    #expect(arguments.flag("full") && !arguments.flag("double") && arguments.string("full") == nil)
}
