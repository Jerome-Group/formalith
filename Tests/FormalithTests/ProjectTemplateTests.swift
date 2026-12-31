import Foundation
import PDFKit
import XCTest
@testable import Formalith

final class ProjectTemplateTests: XCTestCase {
    func testNotebookMathIsTypesetWithoutRewrappingMarkdownOrRunningOutput() {
        let half = "$$\n\\frac{1}{2}\n$$"
        for tex in [#"\frac{1}{2}"#, #"\(\frac{1}{2}\)"#, "$\\frac{1}{2}$", #"\[\frac{1}{2}\]"#, half] {
            XCTAssertEqual(NotebookDocument.formattedOutput(["text/latex": tex, "text/plain": "1/2"]), half)
        }
        XCTAssertEqual(NotebookDocument.formattedOutput(["text/latex": ["a", "+b"]]), "$$\na+b\n$$")
        XCTAssertEqual(NotebookDocument.formattedOutput(["text/markdown": ["**Proof.**\n", "$x$"]]), "**Proof.**\n$x$")
        XCTAssertNil(NotebookDocument.formattedOutput(["text/html": "<p>Hello</p>", "text/plain": "Hello"]))
        XCTAssertNil(NotebookDocument.formattedOutput(["text/latex": "   "]))
    }

    func testChoicesAreDeterministicAndBoundToTheProjectType() throws {
        for kind in Kind.allCases {
            guard let language = kind.projectLanguage else { continue }
            let choices = language.starters
            XCTAssertEqual(choices.last, .blank)
            XCTAssertEqual(Set(choices).count, choices.count)
            let initial = try Record.make(kind: kind, title: "Orbit").content.project
            XCTAssertEqual(initial, Project.starter(language, title: "Orbit"))
            for choice in choices {
                let project = try choice.make(language, title: "Orbit")
                try project.validate()
                XCTAssertEqual(project, try choice.make(language, title: "Orbit"))
                XCTAssertEqual(project.language, language)
                let source = try XCTUnwrap(project.files[project.root]?.text)
                if language == .notebook {
                    let notebook = try NotebookDocument(source)
                    XCTAssertFalse(notebook.cells.isEmpty)
                    XCTAssertEqual(notebook.kernel, "python3")
                } else if language == .manuscript {
                    XCTAssertTrue(source.contains(#"\title{Orbit}"#))
                    XCTAssertTrue(source.contains(#"\author{}"#))
                    XCTAssertFalse(source.contains(#"\bibliography{"#))
                    XCTAssertEqual(source.contains(#"\tableofcontents"#), choice == .formalith)
                } else if choice == .blank {
                    XCTAssertEqual(source, "")
                    XCTAssertNil(project.proofTarget)
                    XCTAssertEqual(project.declaration, "")
                } else {
                    XCTAssertEqual(source, try choice.fileContents(at: project.root))
                }
            }
        }
        XCTAssertThrowsError(try Record.make(kind: .python, title: "N", template: .ams))
        XCTAssertThrowsError(try ProjectTemplate.induction.fileContents(at: "main.py"))
        XCTAssertTrue(try ProjectTemplate.lemma.fileContents(at: "sections/rank.tex").contains(#"\label{lem:rank}"#))
        XCTAssertTrue(try ProjectTemplate.section.fileContents(at: "sections/A&B.tex").contains(#"\section{A\&B}"#))
        XCTAssertEqual(ProjectTemplate.options(for: "proof.LEAN"), Project.Kind.lean.starters)
        XCTAssertEqual(ProjectTemplate.options(for: "remarks.txt"), [.blank])
    }

    func testTemplateArgumentsReachTheWriterOrFailBeforeSaving() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(root, create: true)
        let commands = CommandService(library: library, instance: UUID())
        for options in [
            ["python", "Plot", "--template"],
            ["lean", "Argument", "--template", "matrix"],
            ["sage", "Action", "--author", "A"],
            ["manuscript", "Proof", "--author", "A", "--text", "Complete source"],
            ["manuscript", "Title", "--abstract", "--template", "ieee"],
            ["manuscript", "Proof", "--introduction"],
            ["notebook", "Data", "--template", "sequence", "--template", "blank"]
        ] {
            let response = await commands.handle(Invocation(library: library, arguments: ["new"] + options))
            XCTAssertNotEqual(response.code, 0, options.joined(separator: " "))
        }
        XCTAssertTrue(try library.read().current.isEmpty)
        for kind in Kind.allCases {
            guard let language = kind.projectLanguage else { continue }
            for starter in language.starters {
                let create = Invocation(library: library, arguments: ["new", kind.rawValue, "Orbit", "--template", starter.rawValue])
                let saved = await commands.handle(create)
                XCTAssertEqual(saved.code, 0)
                XCTAssertEqual(try library.get(create.operation).record.content.project,
                               try starter.make(language, title: "Orbit"))
            }
        }
        let request = Invocation(library: library, arguments: [
            "new", "manuscript", "Symmetry", "--template", "ams", "--author", "A & B",
            "--abstract", "We count orbits.", "--introduction", "Start with a square."
        ])
        let reply = await commands.handle(request)
        XCTAssertEqual(reply.code, 0)
        let project = try XCTUnwrap(library.get(request.operation).record.content.project)
        XCTAssertEqual(project, try ProjectTemplate.ams.make(.manuscript, title: "Symmetry", author: "A & B",
                                                          abstract: "We count orbits.", introduction: "Start with a square."))
    }

    @MainActor func testEachPaperClassBuildsWithAndWithoutAuthorshipAndReferences() async throws {
        guard Device.canTypeset else { throw XCTSkip("TeX Live required") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = try Library(directory, create: true)
        let book = try library.save(Record(title: "Symmetry and group actions", content: .source(Source(type: .notes, authors: "Formalith", year: "2026"))))
        for choice in Project.Kind.manuscript.starters {
            for example in [false, true] {
                var project = try choice.make(.manuscript, title: "Counting symmetries",
                    author: example ? "Author & Co." : "",
                    abstract: example ? "We count the symmetries of a square by fixing a vertex." : "",
                    introduction: example ? "A symmetry sends a vertex to one of four vertices. See the notes." : "")
                if example {
                    let path = project.writingFile
                    let text = try XCTUnwrap(project.files[path]?.text)
                    let offset = (text as NSString).range(of: "notes.").location + 5
                    _ = try project.insertCitation(book, in: path, range: NSRange(location: offset, length: 0))
                }
                let record = try library.save(Record(title: "Counting symmetries", content: .project(project)))
                let run = try await Runner(library).execute(record)
                let label = choice.rawValue + (example ? "-cited" : "-empty")
                guard let digest = run.result.builtPDF else {
                    XCTFail(label + " · " + run.result.diagnostics + " " + run.result.output)
                    continue
                }
                let bytes = try library.vault.data(digest)
                let pdf = try XCTUnwrap(PDFDocument(data: bytes))
                if let path = ProcessInfo.processInfo.environment["FORMALITH_TEMPLATE_OUTPUT"] {
                    try bytes.write(to: URL(fileURLWithPath: path).appendingPathComponent(label + ".pdf"), options: .withoutOverwriting)
                }
                let text = pdf.string?.lowercased() ?? ""
                XCTAssertTrue(text.contains("counting symmetries"), label + " " + text)
                XCTAssertFalse(text.contains("??"), label)
                if example {
                    XCTAssertTrue(text.contains("author & co."), label + " " + text)
                    XCTAssertTrue(text.contains("group actions"), label + " " + text)
                    XCTAssertTrue((0..<pdf.pageCount).contains { page in
                        pdf.page(at: page)?.annotations.contains { $0.action is PDFActionGoTo } == true
                    }, label)
                }
            }
        }
    }

    func testEveryWorkedCodeStarterRunsAndTheNamedTheoremsMatch() async throws {
        guard ["PYTHON", "SAGE", "LEAN_PROJECT"].allSatisfy({ ProcessInfo.processInfo.environment["FORMALITH_TEST_" + $0] != nil }) else {
            throw XCTSkip("Set the Python, SageMath and Lean integration paths to run worked starters.")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = try Library(directory, create: true)
        for kind in [Kind.python, .sage, .lean, .notebook] {
            let language = try XCTUnwrap(kind.projectLanguage)
            for choice in language.starters where choice != .blank || kind == .notebook {
                let item = try library.save(Record.make(kind: kind, title: choice.name, template: choice))
                let result = try await Runner(library).execute(item).result
                XCTAssertEqual(result.state, .completed, choice.name + " " + result.output + result.diagnostics)
                if kind == .lean { XCTAssertTrue(result.output.contains("definitionally equal"), result.output) }
                if kind == .notebook { XCTAssertNotNil(result.files["output.ipynb"]) }
                if choice == .plot { XCTAssertNotNil(result.files["curve.png"]) }
                if choice == .linear { XCTAssertTrue(result.output.contains("[[3], [1]]"), result.output) }
            }
        }
    }
}
