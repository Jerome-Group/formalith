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

    func testPlanCreatesLinkedEditableObjectsAndReusesOnlyItsOwnHome() async throws {
        let tools = try toolset()
        let fields = ["subject": "Algebra", "subfield": "Actions", "goal": "Lines",
                      "objective": "Understand the action", "notation": "B fixes a line",
                      "steps": "List the lines\nFind the stabilizer", "why": "Study the action"]
        for _ in 0..<2 {
            let plan = try await call(tools, "organize_study", fields)
            XCTAssertTrue(plan.success, plan.text)
            let note = try await call(tools, "save_note", ["title": "Line", "kind": "Concept", "role": "Definition", "text": "A one-dimensional space."])
            XCTAssertTrue(note.success, note.text)
        }
        let question = try await call(tools, "save_exercise", ["title": "Stabilizers", "prompt": "Which matrices fix the line?", "hints": "Try the first column.\nUse invertibility."])
        XCTAssertTrue(question.success, question.text)
        let state = try Library(folder).read()
        XCTAssertEqual(state.records(.subject).count, 2)
        XCTAssertEqual(state.records(.goal).count, 1)
        let goal = try XCTUnwrap(state.records(.goal).first)
        let subject = try XCTUnwrap(goal.record.subjects.first)
        XCTAssertEqual(state.ancestry(subject).compactMap { state.current[$0]?.title }, ["Actions", "Algebra"])
        XCTAssertEqual(goal.record.content.goal?.path.map(\.title), ["List the lines", "Find the stabilizer"])
        XCTAssertEqual(state.records(.note, goal: goal.id).count, 1)
        let exercise = try XCTUnwrap(state.records(.exercise, goal: goal.id).first?.record.content.exercise)
        XCTAssertEqual(exercise.hints.count, 2)
        XCTAssertTrue(exercise.attempts.isEmpty)
        let other = try library.save(Record(title: "Operators", content: .goal(Goal(notation: "B is an operator"))))
        let second = try toolset(ContextRequest(goal: other.id))
        _ = try await call(second, "save_note", ["title": "Line", "kind": "Concept", "role": "Definition", "text": "A different convention."])
        XCTAssertEqual(try library.read().records(.note).count, 2)
    }

    func testPlanUnderReviewNeverPublishesOrGrantsUnapprovedWork() async throws {
        let tools = try toolset(review: true)
        let result = try await call(tools, "organize_study", ["goal": "Matrices", "subject": "Algebra",
                        "objective": "Choose a basis", "steps": "Compute an example", "why": "Learn by example"])
        XCTAssertTrue(result.success, result.text)
        XCTAssertTrue(result.text.contains("Awaiting review"))
        let state = try library.read()
        XCTAssertTrue(state.records(.subject).isEmpty)
        XCTAssertTrue(state.records(.goal).isEmpty)
        XCTAssertEqual(state.proposals.count, 2)
        let proposal = try XCTUnwrap(state.proposals.first { $0.title == "Matrices" })
        XCTAssertThrowsError(try library.review(proposal, accept: true))
        let home = try XCTUnwrap(state.proposals.first { $0.title == "Algebra" })
        let subject = try XCTUnwrap(library.review(home, accept: true))
        let goal = try XCTUnwrap(library.review(proposal, accept: true))
        XCTAssertEqual(goal.record.subjects, [subject.id])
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
