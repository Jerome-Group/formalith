import Foundation
import XCTest
@testable import Providers
@testable import Formalith

final class WorkspaceAgentTests: XCTestCase {
    private var folder: URL!
    private var library: Library!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        library = try Library(folder, create: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func toolset(_ request: ContextRequest = ContextRequest(), review: Bool = false) throws -> WorkspaceTools {
        let manifest = try request.assemble(in: library, state: library.read())
        return WorkspaceTools(library: library, task: UUID(), context: manifest, mode: .example,
                              options: AgentOptions(access: .full, reviewChanges: review),
                              hooks: AgentHooks(approve: { _ in true }, settings: { AgentOptions() }))
    }

    private func call(_ tools: WorkspaceTools, _ name: String, _ fields: [String: String]) async throws -> ProviderToolResult {
        try await tools.handle(.init(requestID: tools.task, id: UUID().uuidString, name: name,
                                     arguments: .object(fields.mapValues(ProviderJSON.string))))
    }

    func testExclusionSurvivesSearchReadAndEditWithWorkspaceAccess() async throws {
        let marker = "FibreCardinality"
        let block = Block(text: marker + " private entry")
        let hidden = try library.save(Record(title: "Private", content: .note(Note(blocks: [block]))))
        try library.save(Record(title: "Shared", content: .note(Note(blocks: [Block(text: marker + " allowed entry")]))))
        let tools = try toolset(ContextRequest(excluded: [hidden.id]))
        let matches = try await call(tools, "search_workspace", ["query": marker, "literal": "yes"])
        XCTAssertTrue(matches.text.contains("allowed entry"))
        XCTAssertFalse(matches.text.contains("private entry"))
        let ref = ["record": hidden.id.uuidString, "revision": hidden.revision, "block": block.id.uuidString]
        let read = try await call(tools, "read_passage", ref)
        XCTAssertFalse(read.success)
        XCTAssertFalse(read.text.contains(marker))
        let edit = try await call(tools, "edit_text", ref.merging(["text": "Replaced"]) { _, x in x })
        XCTAssertFalse(edit.success)
        XCTAssertEqual(try library.get(hidden.id).revision, hidden.revision)
    }

    func testOneExchangeDoesNotAuthorizeOtherTurnsInSearch() async throws {
        let first = Turn(mode: .discuss, question: "First", answer: "LineCount chosen", status: .finished)
        let next = Turn(mode: .discuss, question: "Later", answer: "LineCount other", status: .finished)
        let chat = try library.save(Record(title: "Geometry", content: .conversation(Dialogue(turns: [first, next]))))
        let tools = try toolset(ContextRequest(selection: chat.reference(block: first.id)))
        let matches = try await call(tools, "search_workspace", ["query": "LineCount", "literal": "yes"])
        XCTAssertFalse(matches.text.contains("LineCount other"))
        let read = try await call(tools, "read_passage", ["record": chat.id.uuidString])
        XCTAssertTrue(read.text.contains("LineCount chosen"))
        XCTAssertFalse(read.text.contains("LineCount other"))
    }
}
