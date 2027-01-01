import Foundation
import Providers
import XCTest
@testable import Formalith

final class InterruptedAnswerTests: XCTestCase {
    @MainActor func testRetryRestoresTheWholeRangeAndScopeOrLeavesTheDraftAlone() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(root, create: true)
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = repo.appendingPathComponent("Resources/Examples/Orbit.pdf")
        let paper = try library.save(XCTUnwrap(Catalog.importFile(file, into: library.vault, kind: .paper).first))
        let pages = try library.pageImages(paper.reference(page: 1), through: 2)
        let note = try library.save(Record(title: "My question", content: .note(Note(blocks: [Block(text: "Use notation v")]))))
        let excluded = UUID()
        let input = Question(chat: UUID(), text: "Explain the transitions.", mode: .discuss, selection: pages.first,
                             additional: [note.id], excluded: [excluded], companions: pages.rest, options: AgentOptions(access: .scoped))
        let session = Session(library: library, stream: { _, _ in
            AsyncThrowingStream { $0.finish(throwing: ProviderError.timedOut) }
        })
        let failed = try await session.ask(input, createChat: true)
        XCTAssertEqual(failed.turn.status, .failed)
        XCTAssertEqual(failed.turn.usage?.samples.count, 0)
        let desk = Desk()
        desk.library = library
        desk.state = try library.read()
        desk.activeChat = input.chat
        desk.access = .full
        desk.composer = "Keep my new idea"
        XCTAssertThrowsError(try desk.prepareRetry(failed.turn))
        XCTAssertEqual(desk.composer, "Keep my new idea")
        XCTAssertNil(desk.attachment)
        desk.composer = ""
        desk.excludedContext = [paper.id]
        XCTAssertThrowsError(try desk.prepareRetry(failed.turn))
        XCTAssertTrue(desk.composer.isEmpty)
        let separate = UUID()
        desk.excludedContext = [separate]
        try desk.prepareRetry(failed.turn)
        XCTAssertEqual(desk.composer, input.text)
        XCTAssertEqual(desk.mode, input.mode)
        XCTAssertEqual(desk.attachment, pages.first)
        XCTAssertEqual(desk.visibleReadings, pages.rest)
        XCTAssertEqual(desk.extraContext, [note.id])
        XCTAssertEqual(desk.excludedContext, [excluded, separate])
        XCTAssertEqual(desk.access, .scoped)
        XCTAssertEqual(desk.retryOf, failed.turn.id)
        XCTAssertEqual(try library.get(input.chat).revision, failed.conversation.revision)

        var retry = input
        retry.id = UUID()
        retry.retryOf = failed.turn.id
        let second = try await session.ask(retry)
        XCTAssertNotEqual(second.turn.id, failed.turn.id)
        XCTAssertEqual(second.turn.usage?.retryOf, failed.turn.id)
        XCTAssertEqual(second.conversation.record.content.conversation?.turns.count, 2)
        XCTAssertEqual(second.turn.companions, pages.rest)

        var broken = failed.turn
        broken.id = UUID()
        broken.request = nil
        broken.chatID = nil
        broken.companions?[0].region?.snapshot = String(repeating: "a", count: 64)
        var missing = failed.conversation
        missing.record.content = .conversation(Dialogue(turns: [broken]))
        let fresh = Desk()
        fresh.library = library
        fresh.state = try library.read()
        fresh.state.current[missing.id] = missing
        fresh.activeChat = missing.id
        XCTAssertThrowsError(try fresh.prepareRetry(broken))
        XCTAssertNil(fresh.retryOf)
        XCTAssertNil(fresh.attachment)
        XCTAssertTrue(fresh.composer.isEmpty)
    }

    func testPreviewNeverBecomesAStoredAnswerAfterFailureCancellationOrMissingCompletion() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(root, create: true)
        for ending in ["cancel", "failed", "incomplete"] {
            let question = Question(chat: UUID(), text: "Explain a group action.", mode: .discuss, options: AgentOptions())
            let hooks = AgentHooks(delta: { text in XCTAssertEqual(text, "unfinished") })
            let session = Session(library: library, hooks: hooks, stream: { _, _ in
                AsyncThrowingStream { output in
                    output.yield(.textDelta("unfinished"))
                    switch ending {
                    case "cancel": output.finish(throwing: CancellationError())
                    case "failed": output.finish(throwing: ProviderError.transport("Interrupted"))
                    default: output.finish()
                    }
                }
            })
            let result = try await session.ask(question, createChat: true)
            let stored = try XCTUnwrap(library.get(question.chat).record.content.conversation?.turns.first)
            XCTAssertEqual(stored.status, ending == "cancel" ? .cancelled : .failed)
            XCTAssertEqual(stored.question, question.text)
            XCTAssertEqual(result.turn.answer, "")
            XCTAssertEqual(stored.answer, "")
            XCTAssertTrue(try library.read().records(.note).isEmpty)
        }
    }
}
