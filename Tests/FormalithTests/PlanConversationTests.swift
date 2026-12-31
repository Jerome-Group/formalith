import Foundation
import Providers
import XCTest
@testable import Formalith

@MainActor final class PlanConversationTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDown() async throws { try? FileManager.default.removeItem(at: root) }

    private func fixture(in library: Library) throws -> (Saved, Turn) {
        let text = "Lemma 6.1. Every orbit is nonempty.\nProof. The identity fixes the point."
        let block = Block(text: text)
        let note = try library.save(Record(title: "Actions", content: .note(Note(blocks: [block]))))
        let chat = UUID()
        let draft = Turn(mode: .teach, question: "Explain why.", passage: note.reference(block: block.id),
                         status: .finished, chatID: chat, submittedExcerpt: text)
        return (try library.save(Record(id: chat, title: "Orbits", content: .conversation(Dialogue(turns: [draft])))), draft)
    }

    private var answer: PlanAnswer {
        let model = "gpt-6-luna"
        let sample = TokenUsage(model: model, input: 20, output: 10, total: 30)
        return PlanAnswer(text: "Lemma 6.1 uses the identity element.", model: model, usage: sample)
    }

    func testPlanLessonReturnsFromOfflinePhoneWithExactSourceAndOneReceipt() async throws {
        let host = MacHost(store: .memory(), directory: root.appendingPathComponent("Shared"), name: "Study", loopback: true)
        defer { host.stop() }
        var requests = 0
        host.answer = { _, _, _ in requests += 1; throw HostFailure.stale }
        let mac = try Library(root.appendingPathComponent("Mac"), create: true)
        try host.share(mac)
        let client = try await HostClient.pair(host.invite().code, kind: .iPhone, loopback: true)
        let space = try await client.list().workspaces[0]
        let url = root.appendingPathComponent("Phone")
        _ = try await client.checkout(space, to: url)
        let phone = try Library(url)
        try host.setPaused(true)
        let (chat, draft) = try fixture(in: phone)
        var switched = draft
        switched.submittedExcerpt = "Another statement"
        XCTAssertThrowsError(try phone.planLesson(switched, in: chat))
        let lesson = try phone.planLesson(draft, in: chat)
        XCTAssertEqual(lesson.prompt.passage, draft.submittedExcerpt)
        let saved = try phone.savePlanAnswer(answer, for: lesson, seconds: 2)
        XCTAssertEqual(try phone.savePlanAnswer(answer, for: lesson, seconds: 3).revision, saved.revision)
        XCTAssertNil(try mac.read().current[chat.id])
        let other = try mac.save(Record(title: "New while away", content: .note(Note())))
        try host.setPaused(false)
        for _ in 0..<2 { _ = try await client.synchronize(phone) }
        XCTAssertEqual(try phone.get(other.id).revision, other.revision)
        let arrived = try mac.get(chat.id)
        XCTAssertEqual(arrived.revision, saved.revision)
        let turns = try XCTUnwrap(arrived.record.content.conversation?.turns)
        XCTAssertEqual(turns.count, 1)
        let turn = try XCTUnwrap(turns.first)
        XCTAssertEqual(turn.id, draft.id)
        XCTAssertEqual(turn.provider, "ChatGPT · gpt-6-luna")
        XCTAssertEqual(turn.submittedExcerpt, draft.submittedExcerpt)
        let link = try XCTUnwrap(turn.inlineLinks?.first?.resolved)
        XCTAssertEqual(link.revision, draft.passage?.revision)
        XCTAssertTrue(try mac.dereference(link).contains(link))
        let usage = UsageReport(state: try mac.read(), local: [])
        XCTAssertEqual(usage.subscription.requests, 1)
        XCTAssertEqual(usage.subscription.total, 30)
        XCTAssertEqual(usage.api.requests, 0)
        XCTAssertEqual(requests, 0)
    }

    func testConcurrentAnswersDontReplaceEachOtherAndNoWorkspaceAgentImpersonation() throws {
        let local = try Library(root, create: true)
        let (chat, draft) = try fixture(in: local)
        let first = try local.planLesson(draft, in: chat)
        let second = try local.planLesson(draft, in: chat)
        let saved = try local.savePlanAnswer(answer, for: first, seconds: 1)
        let other = PlanAnswer(text: "A different response.", model: "other", usage: nil)
        let fork = try local.savePlanAnswer(other, for: second, seconds: 2)
        XCTAssertNotEqual(fork.id, saved.id)
        XCTAssertEqual(try local.get(saved.id).revision, saved.revision)
        XCTAssertEqual(try local.savePlanAnswer(other, for: second, seconds: 3).revision, fork.revision)
        let turn = try XCTUnwrap(fork.record.content.conversation?.turns.first)
        XCTAssertEqual(turn.answer, other.text)
        XCTAssertEqual(turn.chatID, fork.id)
        XCTAssertTrue(turn.context.contains(chat.reference(block: draft.id)))
        XCTAssertThrowsError(try local.planLesson(draft, in: chat))
        let id = UUID()
        var global = draft
        global.chatID = id
        let manager = try local.save(Record(id: id, title: "Workspace", content: .conversation(Dialogue(workspace: true, turns: [global]))))
        XCTAssertThrowsError(try local.planLesson(global, in: manager))
    }
}
