import Foundation
import XCTest
@testable import Formalith
@testable import Vault

final class DeviceMergeTests: XCTestCase {
    private func copies(of item: Record) throws -> (Library, Library, Saved) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let host = try Library(root.appendingPathComponent("Home"), create: true)
        let base = try host.save(item)
        let remote = root.appendingPathComponent("Remote")
        _ = try host.vault.copy(to: remote)
        return (host, try Library(remote), base)
    }

    func testTwoOfflineAnswersAreVisibleWithoutRepeatingEitherRequest() throws {
        for review in [false, true] {
            let id = UUID()
            let question = Turn(mode: .teach, question: "Find a basis", status: .finished, chatID: id)
            let (host, other, base) = try copies(of: Record(id: id, title: "Basis", content: .conversation(Dialogue(turns: [question]))))
            func respond(in library: Library, _ text: String, _ provider: String) throws -> Saved {
                var reply = question
                reply.provider = provider
                reply.answer = text
                reply.usage = UsageEntry(id: UUID(), purpose: .answer, route: .subscription, chat: id, status: "finished")
                var record = base.record
                record.content = .conversation(Dialogue(turns: [reply]))
                return try library.save(record, base: base.revision, author: provider)
            }
            let a = try respond(in: host, "Take the two standard vectors.", "Codex")
            let b = try respond(in: other, "Use the sum and difference of the two vectors.", "ChatGPT")
            let before = try host.read()
            _ = try host.vault.mergeAvailable(from: other.root, deferConflicts: true)
            let policy = DeviceMergePolicy(AgentOptions(access: .full, reviewChanges: review))
            try policy.reconcile(host, old: before, changed: [id])
            let state = try host.reconcile()
            let heads = [a.revision, b.revision].sorted()
            if review {
                XCTAssertEqual(state.conflicts[id]?.map(\.revision), heads)
                XCTAssertEqual(state.records(.conversation).count, 1)
            } else {
                let original = try host.get(id)
                XCTAssertEqual(original.parents.sorted(), heads)
                XCTAssertEqual(original.record, a.record)
                XCTAssertTrue(original.keptBothVersions)
                let alternate = try XCTUnwrap(state.records(.conversation).first { $0.id != id })
                XCTAssertEqual(alternate.record.content.conversation?.origin, b.reference(block: question.id))
                let reply = try XCTUnwrap(alternate.record.content.conversation?.turns.first)
                XCTAssertEqual(reply.answer, b.record.content.conversation?.turns.first?.answer)
                XCTAssertEqual(reply.usage?.id, b.record.content.conversation?.turns.first?.usage?.id)
                XCTAssertEqual(reply.chatID, alternate.id)
                XCTAssertEqual(reply.usage?.chat, alternate.id)
                XCTAssertEqual(alternate.author, b.author)
                try policy.reconcile(host, old: before, changed: [id])
                XCTAssertEqual(try host.read().records(.conversation).count, 2)
            }
        }
    }

    func testReviewCannotBeRelaxedMidTransferOrReplacedWithAnInventedReply() throws {
        let (host, other, base) = try copies(of: Record(title: "Topic", content: .conversation(Dialogue())))
        func append(in library: Library, _ question: String) throws -> Saved {
            var record = base.record
            let turn = Turn(mode: .teach, question: question, status: .finished, chatID: base.id)
            record.content = .conversation(Dialogue(turns: [turn]))
            return try library.save(record, base: base.revision)
        }
        let a = try append(in: host, "Why?")
        let b = try append(in: other, "How?")
        let before = try host.read()
        _ = try host.vault.mergeAvailable(from: other.root, deferConflicts: true)
        let policy = DeviceMergePolicy(AgentOptions(access: .scoped))
            .restricted(by: DeviceMergePolicy(AgentOptions(access: .full, reviewChanges: false)))
        try policy.reconcile(host, old: before, changed: [base.id])
        let state = try host.reconcile()
        XCTAssertEqual(state.conflicts[base.id]?.map(\.revision), [a.revision, b.revision].sorted())
        let item = try XCTUnwrap(state.records(.proposal).first)
        let valid = try XCTUnwrap(item.record.content.proposal)
        var changed = try valid.proposedRecord()
        changed.title = "Replaced without review"
        let proposal = try Proposal(candidate: changed, target: a.ref, why: "Review", role: "merge", turn: nil, heads: valid.heads)
        let stale = try host.save(Record(title: "Stale merge", content: .proposal(proposal)))
        XCTAssertThrowsError(try host.review(stale, accept: true))
        let joined = try XCTUnwrap(host.review(item, accept: true))
        XCTAssertEqual(Set(joined.record.content.conversation!.turns.map(\.question)), ["Why?", "How?"])
        XCTAssertEqual(joined.parents.sorted(), [a.revision, b.revision].sorted())
        XCTAssertThrowsError(try host.review(item, accept: true))
    }

    func testCombineKeepsConcurrentTypingDeterministicAndRefusesOverlaps() {
        let original = "First\nBody\nLast"
        let edits = ["Introduction\nBody\nLast", "First\nBody\nLast\nEnd"]
        XCTAssertEqual(DeviceMergePolicy.combine(base: original, versions: edits), "Introduction\nBody\nLast\nEnd")
        XCTAssertEqual(DeviceMergePolicy.combine(base: original, versions: edits.reversed()), "Introduction\nBody\nLast\nEnd")
        XCTAssertNil(DeviceMergePolicy.combine(base: original, versions: ["First\nOne\nLast", "First\nTwo\nLast"]))
        XCTAssertNil(DeviceMergePolicy.combine(base: original, versions: ["First\nLast", "First\nExtra\nBody\nLast"]))
    }
}
