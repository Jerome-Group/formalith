import Engines
import Foundation
import XCTest
@testable import Formalith

final class ManuscriptTests: XCTestCase {
    func testReviewShowsOnlyChangedFilesAndDetectsANewerEdit() throws {
        let chapter = "notes/flags.tex"
        let root = "main.tex"
        let files: [String: FileValue] = [root: .text("Input"), chapter: .text("Line one\nbad"), "old.tex": .text("old")]
        let project = Project(language: .manuscript, root: root, files: files)
        let before = Record(title: "Flags", content: .project(project))
        let saved = Saved(record: before, revision: String(repeating: "a", count: 64), date: .now, author: "You")
        var candidate = before
        candidate.content.project?.files[chapter] = .text("Line one\nnew")
        candidate.content.project?.files["new.tex"] = .text("next")
        candidate.content.project?.files["old.tex"] = nil
        let proposal = try Proposal(candidate: candidate, target: saved.ref, why: "Fix", role: "Build repair", turn: nil)
        var state = LibraryState()
        state.current[saved.id] = saved
        XCTAssertNil(proposal.obstacle(in: state))
        let preview = try XCTUnwrap(ProjectChanges(from: before, to: proposal.proposedRecord()))
        XCTAssertEqual(preview.paths, ["new.tex", chapter, "old.tex"])
        let change = try preview.lines(in: chapter)
        XCTAssertEqual(change.lines.map(\.text), ["bad", "new"])
        XCTAssertEqual(change.lines.first?.before, 2)
        XCTAssertEqual(change.lines.last?.after, 2)
        XCTAssertEqual(preview.proposed[chapter]?.text, "Line one\nnew")
        XCTAssertFalse(preview.otherChanges)
        candidate.title = "Another title"
        XCTAssertTrue(try XCTUnwrap(ProjectChanges(from: before, to: candidate)).otherChanges)
        state.current[saved.id]?.revision = "newer"
        XCTAssertNotNil(proposal.obstacle(in: state))
    }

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
