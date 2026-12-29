import Foundation
import Providers
import XCTest
@testable import Formalith

final class InsertionTests: XCTestCase {
    private func request(_ text: String, _ language: String = "tex", id: UUID = UUID(), revision: String = "saved") throws -> InsertionRequest {
        let halves = text.components(separatedBy: "¦")
        let name = "Project." + language
        let project = Project(language: .manuscript, root: name, files: [name: .text(halves.joined())])
        let item = Saved(record: Record(id: id, title: name, content: .project(project)), revision: revision, date: Date(), author: "You")
        return try InsertionRequest(item: item, file: name, block: nil, offset: halves[0].utf16.count)
    }

    func testOnlyCompleteAnUnambiguousEnvironmentLocally() async throws {
        let ending = try request("\\begin{lemma}\n% \\begin{align}\n\\begin{equation*}x=y\\end{equation*}\n\\end{lem¦}\n")
        XCTAssertEqual(ending.localText, "ma")
        XCTAssertEqual(try request("\\begin{align*}\n x &= 1\n\\end{al¦\n").localText, "ign*}")
        XCTAssertNil(try request("\\begin{lemma}\n\\end{pr¦}").localText)
        XCTAssertNil(try request("\\begin{lemma}\n% \\end{lem¦}").localText)
        XCTAssertNil(try request("\\begin{lemma}\n\\end{lem¦ma}").localText)
        XCTAssertNil(try request("\\begin{lemma}\n\\end{lem¦}", "py").localText)
        let result = try await ending.complete(options: AgentOptions(), workspace: UUID(), timeout: .zero)
        XCTAssertEqual(result.text, "ma")
        XCTAssertNil(result.execution)
        XCTAssertEqual(result.usage.requests, 0)
        XCTAssertNil(result.reportedTokens)
    }

    func testDoNotDuplicateTheCursorSurroundingsOrTrimCodeIndentation() throws {
        let formula = try request("The number of lines is $¦$.")
        XCTAssertEqual(try formula.decode(#"{"insert":"$4$"}"#), "4")
        XCTAssertEqual(try formula.decode(#"{"insert":"\\frac{8}{2}=4"}"#), #"\frac{8}{2}=4"#)
        let python = try request("def f(q):\n    return ¦\n", "py")
        XCTAssertEqual(try python.decode(#"{"insert":"return q + 1"}"#), "q + 1")
        let body = try request("def f(q):\n¦", "py")
        XCTAssertEqual(try body.decode(#"{"insert":"    return 1\n"}"#), "    return 1\n")
        XCTAssertThrowsError(try python.decode(#"{"insert":"3","other":"run"}"#))
        XCTAssertThrowsError(try python.decode(#"{"insert":""}"#))
        XCTAssertThrowsError(try python.decode("1\nmore text"))
    }

    func testEditorReuseStopsAtOtherDocumentsModelsRevisionsAndWorkspaces() throws {
        let gap = try request("x = ¦", "py")
        let workspace = UUID()
        let now = ContinuousClock.now
        let options = AgentOptions(suggestionsModel: "a", suggestionEffort: "low")
        let original = Insertion(target: gap.target, offset: gap.offset, text: "1", execution: nil,
                                 elapsedMilliseconds: 500, reportedTokens: 10, usage: UsageTotals(), excerptBytes: 4, requestDigest: "digest")
        let memo = RecentInsertion(original, workspace: workspace, options: options, now: now)
        func reuse(_ request: InsertionRequest, in id: UUID? = nil, using settings: AgentOptions? = nil,
                   after seconds: Int = 1) -> Insertion? {
            memo.lookup(request, workspace: id ?? workspace, options: settings ?? options, now: now + .seconds(seconds))
        }
        let hit = try XCTUnwrap(reuse(gap))
        XCTAssertTrue(hit.reused)
        XCTAssertNil(hit.reportedTokens)
        XCTAssertEqual(hit.usage.requests, 0)
        XCTAssertNil(reuse(gap, in: UUID()))
        XCTAssertNil(reuse(try request("x = ¦", "py")))
        XCTAssertNil(reuse(gap, using: AgentOptions(suggestionsModel: "a", suggestionEffort: "high")))
        XCTAssertNil(reuse(gap, after: 601))
        XCTAssertNil(reuse(try request("x = ¦", "py", id: gap.target.record, revision: "newer")))
        XCTAssertNil(reuse(try request("x¦ = ", "py", id: gap.target.record)))
    }
}
