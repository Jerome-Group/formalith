import Foundation
import Providers
import XCTest
@testable import Formalith

final class AgentProjectTests: XCTestCase {
    func testFullAccessStillReviewsAndPreservesTheStatement() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = try Library(dir, create: true)
        let statement = Block(role: .theorem, text: "Adding zero on the right preserves a natural number.")
        let note = try lib.save(Record(title: "Claim", content: .note(Note(blocks: [statement]))))
        let ref = note.reference(block: statement.id, quote: statement.text)
        let context = try ContextRequest(selection: ref).assemble(in: lib, state: lib.read())
        let hooks = AgentHooks(settings: { AgentOptions() })
        let tools = WorkspaceTools(library: lib, task: UUID(), context: context, mode: .formalize,
                                   options: AgentOptions(access: .full, reviewChanges: true), hooks: hooks)
        let target = "∀ n : Nat, n + 0 = n"
        let input: ProviderJSON = .object([
            "title": .string("Right identity"), "language": .string("Lean"),
            "declaration": .string("identity"), "target": .string(target),
            "text": .string("theorem identity (n : Nat) : n + 0 = n := by simp")
        ])
        let reply = try await tools.projectTask("create_project", input: input, reason: "Translate the selected claim")
        XCTAssertTrue(reply.contains("Awaiting review"))
        let state = try lib.read()
        XCTAssertTrue(state.records(.lean).isEmpty)
        let proposal = try XCTUnwrap(state.records(.proposal).first)
        let saved = try XCTUnwrap(lib.review(proposal, accept: true))
        XCTAssertEqual(saved.record.content.project?.basis, ref)
        XCTAssertEqual(saved.record.content.project?.proofTarget, target)
        let run: ProviderJSON = .object(["record": .string(saved.id.uuidString), "revision": .string(saved.revision)])
        do {
            _ = try await tools.projectTask("run_project", input: run, reason: "Check")
            XCTFail("Workspace access must not silently run local code.")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Skipped")) }
        XCTAssertTrue(try lib.read().records(.result).isEmpty)
    }

    func testLateApprovalCannotApplyToANewerRevisionOrAnotherTask() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = try Library(dir, create: true)
        let saved = try lib.save(Record(title: "Proof", content: .project(.starter(.lean))))
        let hooks = AgentHooks(approve: { _ in
            var human = saved.record
            human.title = "Later edit"
            _ = try? lib.save(human, base: saved.revision)
            return true
        })
        let tools = WorkspaceTools(library: lib, task: UUID(), context: ContextManifest(workspace: lib.id, goal: nil),
                                   mode: .discuss, options: AgentOptions(), hooks: hooks)
        do {
            _ = try await tools.read(saved.id, reason: "Inspect")
            XCTFail("The original target moved.")
        } catch { XCTAssertTrue(error.localizedDescription.contains("changed")) }
        await tools.finish()
        do {
            _ = try await tools.read(saved.id, reason: "Inspect again")
            XCTFail("Task ended.")
        } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(try lib.get(saved.id).title, "Later edit")
    }
}
