import Foundation
import XCTest
@testable import Formalith

final class PlanAnswerTests: XCTestCase {
    private let model = PlanModel(slug: "gpt-6-luna", display_name: "Luna", visibility: "list")

    func testBindsOnlySelectedContentAndLimitsConversationHistory() throws {
        let turns = (0..<9).map { Turn(mode: .teach, question: "Question \($0)", answer: "Reply \($0)", status: .finished) }
        let prompt = PlanPrompt(question: "Give me one hint", mode: .teach, passage: "Lemma 1.1. The orbit has four elements.",
                                history: turns + [Turn(mode: .teach, question: "Unsent", status: .finished)])
        let request = try prompt.request(model: model, token: "ephemeral")
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/responses")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer ephemeral")
        let data = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["input", "instructions", "model", "reasoning", "store", "stream"])
        XCTAssertEqual(json["store"] as? Bool, false)
        XCTAssertEqual(json["stream"] as? Bool, true)
        XCTAssertTrue((json["instructions"] as? String)?.contains("one useful hint") == true)
        let messages = try XCTUnwrap(json["input"] as? [[String: Any]])
        XCTAssertEqual(messages.count, 13)
        XCTAssertEqual(messages.first?["content"] as? String, "Question 3")
        let body = String(decoding: data, as: UTF8.self)
        for unrelated in ["Unsent", "ephemeral", "Question 1", "formalith://"] { XCTAssertFalse(body.contains(unrelated)) }
        XCTAssertTrue(body.contains("Lemma 1.1."))
        XCTAssertThrowsError(try PlanPrompt(question: "Read", mode: .teach, drawing: Data("strokes".utf8)).request(model: model, token: "test"))
    }

    func testPlanLessonPresetsAndUnknownModelsUseOnlySupportedEfforts() throws {
        for (id, effort) in [("gpt-6-luna", "max"), ("gpt-6.2-sol", "medium"), ("gpt-6.3-astra", "medium"), ("other", nil)] {
            let pick = PlanModel(slug: id, display_name: id, visibility: "list")
            let request = try PlanPrompt(question: "Explain this proof", mode: .teach).request(model: pick, token: "test")
            let data = try XCTUnwrap(request.httpBody)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual((body["reasoning"] as? [String: String])?["effort"], effort, id)
            XCTAssertEqual(body["model"] as? String, id)
        }
    }

    func testDefaultPrefersBalancedThenLightFromVisibleAccountChoices() {
        let deep = PlanModel(slug: "gpt-6.3-astra", display_name: "Astra", visibility: "list")
        let sol = PlanModel(slug: "gpt-6.2-sol", display_name: "Sol", visibility: "list")
        XCTAssertEqual(PlanModel.initial([deep, model, sol]), sol)
        XCTAssertEqual(PlanModel.initial([deep, model]), model)
        XCTAssertEqual(PlanModel.initial([deep]), deep)
        XCTAssertEqual(model.menuLabel, "Light · Luna · max")
    }

    func testOnlyCompleteAnswersAndMeasuredTokensReachTheLesson() throws {
        var parser = PlanStream()
        for line in [
            #"event: response.output_item.added"#,
            #"data: {"type":"response.output_item.added","item":{"id":"interim","type":"message","role":"assistant","phase":"commentary"}}"#,
            #"data: {"type":"response.output_text.delta","item_id":"interim","delta":"I will read."}"#,
            #"data: {"type":"response.output_item.added","item":{"id":"a","type":"message","role":"assistant","phase":"final_answer"}}"#
        ] {
            XCTAssertNil(try parser.read(line))
            XCTAssertNil(parser.preview())
        }
        XCTAssertNil(try parser.read(#"data: {"type":"response.output_text.delta","item_id":"a","delta":"Three"}"#))
        XCTAssertEqual(parser.preview(), "Three")
        let final = #"data: {"type":"response.completed","response":{"status":"completed","model":"actual","reasoning":{"effort":"max"},"output":[{"type":"message","role":"assistant","phase":"commentary","content":[{"type":"output_text","text":"I will read."}]},{"type":"message","role":"assistant","phase":"final_answer","content":[{"type":"output_text","text":"Three vectors."}]}],"usage":{"input_tokens":170,"output_tokens":30,"total_tokens":200,"input_tokens_details":{"cached_tokens":100},"output_tokens_details":{"reasoning_tokens":20}}}}"#
        let answer = try XCTUnwrap(parser.read(final))
        XCTAssertEqual(answer.text, "Three vectors.")
        XCTAssertEqual(answer.effort, "max")
        XCTAssertEqual(answer.model, "actual")
        XCTAssertEqual(answer.usage?.count, 200)
        XCTAssertEqual(answer.usage?.reasoning, 20)
        XCTAssertEqual(answer.usage?.cached, 100)
        for line in [#"data: {"type":"response.failed"}"#, #"data: {"type":"response.incomplete"}"#, "data: [DONE]", "data: {"] {
            var stopped = PlanStream()
            XCTAssertThrowsError(try stopped.read(line)) { XCTAssertEqual($0 as? PlanError, .interrupted) }
        }
        let limit = try XCTUnwrap(HTTPURLResponse(url: URL(string: "https://api.openai.com/v1/responses")!,
                                                  statusCode: 429, httpVersion: nil, headerFields: nil))
        XCTAssertThrowsError(try PlanService.check(limit)) { XCTAssertEqual($0 as? PlanError, .limit) }
    }
}
