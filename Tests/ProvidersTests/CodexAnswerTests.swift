#if os(macOS)
import XCTest
@testable import Providers

final class CodexAnswerTests: XCTestCase {
    private func item(_ id: String, phase: String? = nil, text: String = "") -> ProviderJSON {
        .object(["type": .string("agentMessage"), "id": .string(id), "text": .string(text),
                 "phase": phase.map(ProviderJSON.string) ?? .null])
    }

    func testProgressNeverEntersLessonOrToolOutput() throws {
        var answer = CodexAnswer()
        answer.started(item("p", phase: "commentary"))
        XCTAssertNil(answer.delta("Working", id: "p"))
        XCTAssertNil(answer.completed(item("p", phase: "commentary", text: "Working")))
        XCTAssertThrowsError(try answer.result())
        XCTAssertNil(answer.delta("late", id: "p"))
        answer.started(item("a", phase: "partial_answer"))
        XCTAssertEqual(answer.delta("Step", id: "a"), "Step")
        XCTAssertNil(answer.completed(item("a", phase: "partial_answer", text: "Step one.")))
        answer.started(item("b", phase: "final_answer"))
        XCTAssertEqual(answer.delta("Step two.", id: "b"), "\n\nStep two.")
        XCTAssertNil(answer.completed(item("b", phase: "final_answer", text: "Step two.")))
        XCTAssertEqual(try answer.result(), "Step one.\n\nStep two.")
    }

    func testUnknownPhaseWaitsForCompletedTextAndDeduplicates() throws {
        var answer = CodexAnswer()
        answer.started(item("p"))
        XCTAssertNil(answer.delta("Unclassified", id: "p"))
        XCTAssertNil(answer.completed(item("p", phase: "commentary", text: "Unclassified")))
        XCTAssertNil(answer.delta("a", id: "old"))
        XCTAssertEqual(answer.completed(item("old", text: "answer")), "answer")
        XCTAssertNil(answer.completed(item("old", text: "answer")))
        XCTAssertEqual(try answer.result(), "answer")
    }

    func testIncompleteMessageIsNotACompletedAnswer() {
        var answer = CodexAnswer()
        answer.started(item("a", phase: "final_answer"))
        XCTAssertNotNil(answer.delta("The first step", id: "a"))
        XCTAssertThrowsError(try answer.result())
    }

    func testACompletedFragmentCannotHideAnUnfinishedFinalMessage() {
        var answer = CodexAnswer()
        _ = answer.completed(item("a", phase: "partial_answer", text: "First step."))
        answer.started(item("b", phase: "final_answer"))
        XCTAssertThrowsError(try answer.result())
    }

    func testStructuredOutputRequiresAnObjectAndAnEligibleRoute() throws {
        let object: ProviderJSON = .object(["type": .string("object")])
        let compatible = ProviderRoute.openAICompatible(OpenAIEndpoint(baseURL: URL(string: "https://fixture.invalid/v1")!))
        func request(_ route: ProviderRoute, schema: ProviderJSON?) -> ProviderRequest {
            ProviderRequest(route: route, input: [.text("Suggest one title")], outputSchema: schema)
        }
        try request(.codexChatGPT, schema: object).validate(handler: nil)
        try request(compatible, schema: nil).validate(handler: nil)
        XCTAssertThrowsError(try request(.codexChatGPT, schema: .array([])).validate(handler: nil))
        XCTAssertThrowsError(try request(compatible, schema: object).validate(handler: nil))
    }

    func testErrorsUseSafeCategoryWithoutReturningRawProviderDetails() {
        let failure = CodexAnswer.failure(.object(["codexErrorInfo": .object(["responseStreamDisconnected": .object([:])]),
                                                  "message": .string("private data")]))
        XCTAssertTrue(failure.localizedDescription.contains("connection"))
        XCTAssertFalse(failure.localizedDescription.contains("private data"))
        XCTAssertFalse(CodexAnswer.failure(.null).localizedDescription.contains("account"))
    }
}
#endif
