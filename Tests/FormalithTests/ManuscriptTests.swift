import Engines
import Foundation
import PDFKit
import XCTest
@testable import Formalith

final class ManuscriptTests: XCTestCase {
    @MainActor func testAutocompileUsesGlobalPreferenceAndOnlyBuildsTheActiveManuscript() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = StudyPreferences(defaults: defaults)
        XCTAssertEqual(prefs.value(.autoBuild), "true")
        try prefs.apply(.autoBuild, from: "true", to: "false")
        XCTAssertEqual(StudyPreferences(defaults: defaults).value(.autoBuild), "false")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = try Library(dir, create: true)
        let paper = try library.save(Record.make(kind: .manuscript, title: "Conjugation"))
        let script = try library.save(Record.make(kind: .python, title: "A computation"))
        let desk = Desk()
        desk.library = library
        desk.state = try library.read()
        desk.visit(.item(paper.id))
        let session = desk.session(paper.id)
        session.queueBuild(paper.id, desk: desk, enabled: true, delay: .milliseconds(80))
        session.queueBuild(paper.id, desk: desk, enabled: false)
        XCTAssertFalse(session.buildScheduled)
        desk.visit(.item(script.id))
        session.queueBuild(paper.id, desk: desk, enabled: true)
        desk.session(script.id).queueBuild(script.id, desk: desk, enabled: true)
        XCTAssertFalse(session.buildScheduled)
        XCTAssertFalse(desk.session(script.id).buildScheduled)
        try await Task.sleep(for: .milliseconds(125))
        XCTAssertTrue(desk.jobs.isEmpty)
        XCTAssertTrue(try library.read().records(.result).isEmpty)
    }

    @MainActor func testAutocompileDebouncesAndRecoversFromABadEdit() async throws {
        guard Device.canTypeset else { throw XCTSkip("TeX Live required") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = try Library(dir, create: true)
        let paper = try library.save(Record.make(kind: .manuscript, title: "An orbit"))
        let desk = Desk()
        desk.library = library
        desk.state = try library.read()
        desk.visit(.item(paper.id))
        let session = desk.session(paper.id)
        session.setup(paper, anchor: nil)
        let path = "sections/introduction.tex"
        func edit(_ text: String) {
            desk.mutate(paper.id) { record in
                if case .project(var project) = record.content {
                    project.files[path] = .text("\\section{Introduction}\n" + text)
                    record.content = .project(project)
                }
            }
            session.queueBuild(paper.id, desk: desk, enabled: true, delay: .milliseconds(60))
        }
        func waitForBuild() async throws -> [(Saved, ResultRecord)] {
            let limit = ContinuousClock.now + .seconds(75)
            while session.buildScheduled || session.job != nil {
                XCTAssertLessThanOrEqual(desk.jobs.count, 1)
                guard ContinuousClock.now < limit else { throw Problem.message("Timed out during automatic build.") }
                try await Task.sleep(for: .milliseconds(50))
            }
            return desk.state.results(for: paper.id)
        }
        session.queueBuild(paper.id, desk: desk, enabled: true, delay: .milliseconds(10))
        let initial = try await waitForBuild()
        XCTAssertEqual(initial.count, 1)
        let first = try XCTUnwrap(initial.first?.1.builtPDF)
        session.queueBuild(paper.id, desk: desk, enabled: true)
        XCTAssertFalse(session.buildScheduled, "An unchanged project should reuse its saved PDF.")

        edit("Transient text")
        edit(#"A broken \undefinedControlSequenceForTest"#)
        let failed = try await waitForBuild()
        XCTAssertEqual(failed.count, 2)
        XCTAssertNotEqual(failed.first?.1.state, .completed)
        XCTAssertEqual(BuildPreview(failed).visible(preferPartial: false)?.builtPDF, first)
        session.queueBuild(paper.id, desk: desk, enabled: true)
        XCTAssertFalse(session.buildScheduled, "Do not keep retrying the same failed input.")

        edit("First repair")
        try await Task.sleep(for: .milliseconds(140))
        edit("Latest correction")
        let repaired = try await waitForBuild()
        XCTAssertEqual(repaired.count, 4)
        let latest = try XCTUnwrap(repaired.first?.1)
        XCTAssertEqual(latest.input?.revision, try library.get(paper.id).revision)
        let digest = try XCTUnwrap(latest.builtPDF)
        XCTAssertNotEqual(digest, first)
        let pdf = try XCTUnwrap(PDFDocument(data: library.vault.data(digest)))
        XCTAssertTrue(pdf.string?.contains("Latest correction") == true)
        XCTAssertFalse(pdf.string?.contains("First repair") == true)
        session.end()
    }

    func testGeneratedPaperBuildsReproduciblyWithLinkedStatementsAndSourceNavigation() async throws {
        guard Device.canTypeset else { throw XCTSkip("TeX Live required") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = try Library(dir, create: true)
        let paper = try Project.generatedPaper(formattedTitle: "Counting an Orbit with Cosets", abstract: #"""
        The orbit of a point can be counted without listing its elements. We identify the repetitions
        in the orbit map and use them to count the symmetries of a square.
        """#, body: #"""
        \section{The orbit map}
        Let a finite group \(G\) act on a set \(X\). Fix a point \(x \in X\).
        Different elements of \(G\) may take \(x\) to the same point.
        \begin{definition}
        The stabilizer of \(x\) is the subgroup \(H = \{g \in G : gx = x\}\).
        \end{definition}
        \begin{lemma}\label{lem:fibres}
        For \(g,k\in G\), the equality \(gx=kx\) holds exactly when \(gH=kH\).
        \end{lemma}
        \begin{proof}
        Applying \(k^{-1}\) to both points gives \(gx=kx\) if and only if \(k^{-1}g\in H\).
        This is the criterion for equality of the two left cosets.
        \end{proof}
        \begin{theorem}[Orbit--stabilizer]\label{thm:orbit}
        The map \(gH\mapsto gx\) is a bijection from \(G/H\) to the orbit \(Gx\). Consequently
        \begin{equation}\label{eq:orbit}
            |Gx| = [G:H] = \frac{|G|}{|H|}.
        \end{equation}
        \end{theorem}
        \begin{proof}
        \namedref{Lemma}{lem:fibres} gives both well-definedness and injectivity.
        Every point in the orbit has the form \(gx\), which gives surjectivity.
        \end{proof}
        \section{The square}
        \namedref{Theorem}{thm:orbit} applies to the eight symmetries of a square.
        Each row evaluates \eqref{eq:orbit} for a different choice of point.
        \begin{center}
        \begin{tabular}{lrr}\toprule
        Point & Stabilizer order & Orbit size \\ \midrule
        Vertex & 2 & 4 \\
        Edge midpoint & 2 & 4 \\
        Centre & 8 & 1 \\ \bottomrule
        \end{tabular}
        \end{center}
        """#)
        let saved = try library.save(Record(title: "Orbit", content: .project(paper)))
        let run = try await Runner(library).execute(saved)
        let digest = try XCTUnwrap(run.result.builtPDF, run.result.diagnostics)
        let bytes = try library.vault.data(digest)
        let pdf = try XCTUnwrap(PDFDocument(data: bytes))
        let page = try XCTUnwrap(pdf.page(at: 0))
        let first = try XCTUnwrap(page.string).lowercased()
        XCTAssertTrue(first.contains("contents"), first)
        XCTAssertTrue(first.contains("abstract"))
        XCTAssertTrue(page.string?.contains("Lemma 1.2") == true)
        XCTAssertTrue(page.string?.contains("Theorem 1.3") == true)
        XCTAssertFalse(page.string?.contains("??") == true)
        let references = page.annotations.compactMap { ($0.action as? PDFActionGoTo)?.destination ?? $0.destination }
        XCTAssertGreaterThanOrEqual(references.count, 3)
        XCTAssertTrue(references.allSatisfy { $0.page === page })
        let navigation = try run.result.navigation(saved, library: library)
        let jump = try await Device.engines.texToPDF(build: navigation, path: "sections/introduction.tex", line: 8)
        XCTAssertEqual(jump?.page, 1)
        let second = try await Runner(library).execute(saved)
        XCTAssertEqual(digest, second.result.builtPDF)
        if let path = ProcessInfo.processInfo.environment["FORMALITH_PAPER_FIXTURE"] {
            try bytes.write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
        }
    }

    @MainActor
    func testPaperContentsCitationsAndBackLandOnExactPages() async throws {
        guard Device.canTypeset else { throw XCTSkip("TeX Live required") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = try Library(dir, create: true)
        let source = try library.save(Record(title: "Symmetry and group actions",
            content: .source(Source(type: .notes, authors: "Formalith", year: "2026", pages: 2))))
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let fixture = tests.deletingLastPathComponent().appendingPathComponent("Resources/Examples/Orbit.tex")
        var paper = try Project.generatedPaper(formattedTitle: "Orbits, stabilizers and the symmetries of a square",
            abstract: #"""
            A symmetry can move a vertex to four positions, yet a square has eight symmetries.
            We explain this discrepancy by identifying the fibers of the orbit map. The same
            argument counts the orbit of any point under an action of a finite group.
            """#, body: String(contentsOf: fixture, encoding: .utf8))
        let example = try library.save(Record(title: "Orbit", content: .project(paper)))
        let sample = try await Runner(library).execute(example)
        let file = try XCTUnwrap(sample.result.builtPDF, sample.result.diagnostics)
        let data = try library.vault.data(file)
        if let path = ProcessInfo.processInfo.environment["FORMALITH_ORBIT_EXAMPLE"] {
            try data.write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
        }
        let document = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(document.pageCount, 2)
        let selected = try XCTUnwrap(document.findString("An orbit has one point for each left coset of the stabilizer.").first)
        XCTAssertEqual(selected.pages.first, document.page(at: 1))
        let key = try paper.cite(source)
        let path = "sections/introduction.tex"
        let text = try XCTUnwrap(paper.files[path]?.text)
        paper.files[path] = .text(text + "For the orbit map in the accompanying study notes, see \\cite[p.~2]{\(key)}.\n")
        let saved = try library.save(Record(title: "Symmetry", content: .project(paper)))
        let build = try await Runner(library).execute(saved)
        let digest = try XCTUnwrap(build.result.builtPDF, build.result.diagnostics)
        let bytes = try library.vault.data(digest)
        let pdf = try XCTUnwrap(PDFDocument(data: bytes))
        if let path = ProcessInfo.processInfo.environment["FORMALITH_CITATION_FIXTURE"] {
            try bytes.write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
        }
        XCTAssertEqual(pdf.pageCount, 2)
        let first = try XCTUnwrap(pdf.page(at: 0)), second = try XCTUnwrap(pdf.page(at: 1))
        XCTAssertTrue(first.string?.contains("References") == true, first.string ?? "")
        XCTAssertTrue(second.string?.contains("Symmetry and group actions") == true)
        XCTAssertFalse((pdf.string ?? "").contains("??"))
        let contents = first.annotations.compactMap { $0.action as? PDFActionGoTo }
        let next = try XCTUnwrap(contents.first { $0.destination.page === second })
        let links = second.annotations.compactMap { $0.action as? PDFActionGoTo }
        let previous = try XCTUnwrap(links.first { $0.destination.page === first })
        XCTAssertTrue(links.contains(where: { $0.destination.page === second }))
        let preview = try XCTUnwrap(second.annotations.compactMap(ReferencePreview.linkedStatement).first)
        XCTAssertEqual(preview.source, "Lemma 2.1 · p. 1")
        XCTAssertTrue(preview.text.contains("left coset"))
        XCTAssertFalse(preview.text.contains("Proof"))
        XCTAssertNotNil(preview.image)
        let definitions = first.annotations.compactMap(ReferencePreview.linkedStatement)
        XCTAssertEqual(definitions.map(\.source), ["Definition 1.1 · p. 1"])
        XCTAssertFalse(definitions.contains { $0.text.contains("Which motions") })
        let reader = ReaderController()
        let view = CapturePDF(frame: CGRect(x: 0, y: 0, width: 720, height: 780))
        reader.connect(view)
        reader.document = pdf
        view.document = pdf
        defer { reader.disconnect(view) }
        reader.go(1)
        view.perform(next)
        XCTAssertEqual(reader.page, 2)
        view.perform(previous)
        XCTAssertEqual(reader.page, 1)
        reader.back()
        XCTAssertEqual(reader.page, 2)
        let navigation = try build.result.navigation(saved, library: library)
        let sourceLine = text.components(separatedBy: "\n").firstIndex { $0.contains("The two motions") }
        let jump = try await Device.engines.texToPDF(build: navigation, path: path, line: XCTUnwrap(sourceLine) + 1)
        let target = try XCTUnwrap(jump)
        XCTAssertEqual(target.page, 2)
        let origin = try await Device.engines.pdfToTeX(build: navigation, page: target.page, x: target.x, y: target.y)
        XCTAssertEqual(origin?.path, path)
        XCTAssertEqual(try library.read().paperLinks(for: saved), [source.ref])
    }

    @MainActor func testChoosingAFileRevealsItsEditorFromAPreviewOrNotebook() {
        let session = ProjectSession()
        session.showing = .preview
        session.showFile("sections/abstract.tex")
        XCTAssertEqual(session.path, "sections/abstract.tex")
        XCTAssertEqual(session.showing, .split)
        session.showing = .notebook
        session.showFile("data.py")
        XCTAssertEqual(session.showing, .source)
        session.showFile("more.py")
        XCTAssertEqual(session.showing, .source)
        XCTAssertEqual(session.path, "more.py")
    }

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
        guard Device.canTypeset else { throw XCTSkip("TeX Live required") }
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
