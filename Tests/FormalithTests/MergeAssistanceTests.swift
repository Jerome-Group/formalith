import Foundation
import XCTest
@testable import Formalith

final class MergeAssistanceTests: XCTestCase {
    func testAmbiguityStaysOpenAndClearRepliesRespectReviewAndCurrentVersions() throws {
        let section = Block(text: "Use the adjacency sum")
        let record = Record(title: "Normalization", content: .note(Note(blocks: [section])))
        let a = Saved(record: record, revision: "a", date: Date(), author: "First")
        var b = a
        b.revision = "b"
        try b.record.edit(text: "Use the average", block: section.id)
        var state = LibraryState()
        state.conflicts[a.id] = [a, b]
        state.current[a.id] = a
        let workspace = UUID()
        var options = AgentOptions()
        func prepare(_ instructions: String) throws -> MergeAssistance {
            try MergeAssistance(source: a, versions: [a, b], instructions: instructions,
                                workspace: workspace, options: options)
        }
        let rewrite = #"{"replacement":"Use the average"}"#
        let neutral = try prepare("")
        XCTAssertEqual(neutral.response.purpose, .merge)
        XCTAssertEqual(neutral.response.material, a.id)
        XCTAssertEqual(neutral.response.workspace, workspace)
        XCTAssertTrue(neutral.response.request.tools.isEmpty)
        let undecided = #"{"question":"Should T denote the sum or its average?"}"#
        guard case .question(let message) = try neutral.answer(undecided, in: state, options: options) else { return XCTFail() }
        XCTAssertTrue(message.contains("average"))
        XCTAssertThrowsError(try neutral.answer("Choose one", in: state, options: options))
        XCTAssertThrowsError(try neutral.answer(#"{"replacement":"aaa","question":"bbb"}"#, in: state, options: options))
        guard case .review(let pending) = try neutral.answer(rewrite, in: state, options: options) else { return XCTFail() }
        XCTAssertEqual(Set(pending.content.proposal?.heads ?? []), ["a", "b"])
        let chosen = try prepare("Use the averaging convention.")
        guard case .apply(let selected) = try chosen.answer(rewrite, in: state, options: options) else { return XCTFail() }
        XCTAssertEqual(selected.content.note?.blocks.first?.text, "Use the average")
        options.reviewChanges = true
        guard case .review = try chosen.answer(rewrite, in: state, options: options) else { return XCTFail() }
        let protected = try prepare("Use the averaging convention.")
        options.reviewChanges = false
        guard case .review = try protected.answer(rewrite, in: state, options: options) else { return XCTFail() }
        XCTAssertThrowsError(try chosen.check(state, excluded: [a.id]))
        state.waiting[a.id] = ["pending"]
        XCTAssertThrowsError(try chosen.answer(rewrite, in: state, options: options))
        state.waiting[a.id] = nil
        b.revision = "c"
        state.conflicts[a.id]?.append(b)
        XCTAssertThrowsError(try chosen.answer(rewrite, in: state, options: options))
    }
}
