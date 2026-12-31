import Foundation
import Providers
import XCTest
@testable import Formalith

final class InterruptedAnswerTests: XCTestCase {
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
