import Engines
import Foundation
import XCTest
@testable import Formalith

final class ManuscriptTests: XCTestCase {
    func testBuildRepairKeepsTheOriginalAndReopensWithSyncTeX() async throws {
        guard Device.installed["latexmk"] != nil else { throw XCTSkip("TeX Live required") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = try Library(dir, create: true)
        let chapter = "paper/notes/chapter.tex"
        let original = #"""
        \secton{Groups}
        A \textbff{group} is a set with a binary operation.
        """#
        var project = Project(language: .manuscript, root: "paper/main.tex", files: [
            "paper/main.tex": .text(#"""
            \documentclass{article}
            \begin{document}
            \input{notes/chapter}
            \end{document}
            """#),
            chapter: .text(original)
        ])
        let draft = try lib.save(Record(title: "Groups", content: .project(project)))
        let runner = Runner(lib)
        let proposed = try await runner.repair(draft, review: true)
        XCTAssertEqual(try lib.get(draft.id), draft)
        XCTAssertNotNil(proposed.result.files["proposed.pdf"], proposed.result.output + proposed.result.diagnostics)
        let applied = try await runner.repair(draft, review: false)
        guard !AgentOptions.load().reviewChanges else {
            XCTAssertNotNil(applied.result.files["proposed.pdf"])
            return
        }
        XCTAssertEqual(applied.result.state, .completed)
        let run = try lib.save(applied.record)
        let reopened = try Library(dir)
        let item = try reopened.get(draft.id)
        XCTAssertEqual(try reopened.dereference(draft.ref).record.content.project?.files[chapter]?.text, original)
        guard case .result(let stored) = try reopened.get(run.id).record.content else { return XCTFail() }
        let map = try stored.navigation(item, library: reopened)
        let jump = try await Device.engines.texToPDF(build: map, path: chapter, line: 2)
        let page = try XCTUnwrap(jump)
        let source = try await Device.engines.pdfToTeX(build: map, page: page.page, x: page.x, y: page.y)
        XCTAssertEqual(source?.path, chapter)
        XCTAssertThrowsError(try stored.navigation(draft, library: reopened))

        project.files[chapter] = .text(original + "\n" + #"\unknownTerm{G}"#)
        let broken = try lib.save(Record(title: "Needs judgment", content: .project(project)))
        let stopped = try await runner.repair(broken, review: false)
        XCTAssertEqual(stopped.result.state, .failed)
        XCTAssertTrue(stopped.result.output.contains("No edits saved"))
        XCTAssertEqual(try lib.get(broken.id), broken)
    }
}

