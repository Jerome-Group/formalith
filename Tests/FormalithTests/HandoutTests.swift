import Foundation
import XCTest
@testable import Formalith

final class HandoutTests: XCTestCase {
    func testBarePowersInHeadingsBecomeMathWithoutRewritingCodeOrLinks() throws {
        let handout = try Handout()
        XCTAssertEqual(handout.title("Why 3^4-1?"), #"Why \(3^4-1\)?"#)
        XCTAssertEqual(handout.title("Scale x^12 by $x^{-2}$"), #"Scale \(x^{12}\) by \(x^{-2}\)"#)
        XCTAssertFalse(handout.title("Use `3^4-1`").contains(#"\("#))
        XCTAssertFalse(handout.title("Copy https://example.org/q/3^4").contains(#"\("#))
        XCTAssertFalse(handout.title("Work with abc^2, mask ^2 or a^2.py").contains(#"\("#))
    }

    func testNoteMakesARealAbstractOnlyWhenItHasOneAndNeverRepeatsIt() throws {
        let library = try Handout()
        let heading = Block(role: .heading, text: "Introduction")
        let summary = Block(text: "We count orbits of a finite group $G$.")
        let statement = Block(role: .theorem, text: "The orbit is finite.")
        let state = LibraryState()
        for body in [[summary, heading, statement], [Block(role: .heading, text: "Abstract"), summary, heading, statement],
                     [statement]] {
            let note = Note(blocks: body)
            let saved = Saved(record: Record(title: "Counting", content: .note(note)), revision: "1", date: .now, author: "You")
            let paper = try library.manuscript(saved, note: note, in: state)
            let main = try XCTUnwrap(paper.files[paper.root]?.text)
            XCTAssertTrue(main.contains(#"\tableofcontents"#))
            let first = try XCTUnwrap(paper.files["sections/abstract.tex"]?.text)
            let introduction = try XCTUnwrap(paper.files["sections/introduction.tex"]?.text)
            XCTAssertEqual(first.contains(#"finite group \(G\)"#), body.count > 1)
            XCTAssertFalse(introduction.contains("We count"))
            XCTAssertEqual(introduction.components(separatedBy: #"\section{Introduction}"#).count, 2)
            XCTAssertFalse(introduction.contains("References"))
        }
    }

    func testNewManuscriptOpensForWritingAndSuppliesItsOwnStructure() throws {
        let empty = Project.newPaper(title: "Orbits & stabilizers")
        XCTAssertEqual(empty.writingFile, "sections/introduction.tex")
        XCTAssertEqual(empty.files["sections/abstract.tex"]?.text, "")
        XCTAssertEqual(empty.files[empty.writingFile]?.text, "\\section{Introduction}\n")
        XCTAssertEqual(TeX.heading(#"Compare $G_x$ & 3^4-1"#), #"Compare \(G_x\) \& \(3^{4}-1\)"#)
        XCTAssertEqual(TeX.heading("https://example.org/3^4"), TeX.literal("https://example.org/3^4"))
        let paper = Project.newPaper(title: "Counting", abstract: "Count the orbits.", introduction: "Let $G$ act.")
        XCTAssertEqual(paper.files["sections/abstract.tex"]?.text, "\\begin{abstract}\nCount the orbits.\n\\end{abstract}\n")
        XCTAssertEqual(paper.files[paper.writingFile]?.text, "\\section{Introduction}\nLet $G$ act.\n")
        var custom = paper
        custom.files[paper.root] = .text("A different main file")
        XCTAssertEqual(custom.writingFile, custom.root)
    }

    func testStarterUsesTheActualTitleAndStillAcceptsTheFirstCitation() throws {
        let record = try Record.make(kind: .manuscript, title: #"Sets & maps_1 at 50%: \alpha"#)
        var project = try XCTUnwrap(record.content.project)
        let title = try XCTUnwrap(project.files["main.tex"]?.text)
        XCTAssertTrue(title.contains(#"Sets \& maps\_1 at 50\%: \textbackslash{}alpha"#))
        XCTAssertFalse(title.contains("Research notes"))
        XCTAssertFalse(title.contains(#"\bibliography"#))
        XCTAssertNil(project.files["references.bib"])
        XCTAssertFalse(project.files.values.contains { $0.text?.contains("Start writing here") == true })
        let paper = Saved(record: Record(title: "Functions", content: .source(Source(authors: "Euler"))),
                          revision: String(repeating: "1", count: 64), date: .now, author: "You")
        let citation = try project.insertCitation(paper, in: "sections/introduction.tex", range: NSRange(location: 0, length: 0))
        XCTAssertTrue(project.files["sections/introduction.tex"]?.text?.contains("\\cite{\(citation.key)}") == true)
        XCTAssertEqual(project.files[project.root]?.text?.components(separatedBy: #"\bibliography{"#).count, 2)
    }

    func testHandoutPreservesTheProofAndItsSourceWithoutPublishingTheWorkspace() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = try Library(folder, create: true)
        let source = try library.save(Record(title: "Linear maps", content: .source(Source(pages: 2))))
        let page = source.reference(page: 2)
        let cited = InlineLink(text: "[[R1:p2]]", label: "Linear maps · p. 2", targets: [page])
        let statement = Block(role: .theorem, text: #"**Theorem.** The kernel of $T$ is a subspace. [[R1:p2]]"#,
                              citations: [page], inlineLinks: [cited])
        let argument = Block(role: .proof, text: #"""
        We have $T(0)=0$. For $x,y\in\ker T$ and $a,b\in\R$,
        $$
        T(ax+by)=aT(x)+bT(y)=0.
        $$
        This is **closure**. [[R1:p2]]
        """#, citations: [page], inlineLinks: [cited])
        let note = Note(blocks: [statement, argument, Block(role: .equation, text: "0+0=0")], sources: [page], draft: true)
        let study = try library.save(Record(title: "Kernels & images", content: .note(note)))
        let copy = try library.develop(study, as: .manuscript)
        let draft = try XCTUnwrap(copy.content.project)
        XCTAssertEqual(draft.basis, study.ref)
        let savedCopy = try library.save(copy)
        let state = try library.read()
        XCTAssertEqual(state.sourceNote(for: savedCopy), study.ref)
        XCTAssertEqual(state.paperLinks(for: savedCopy), [study.ref, page])
        let shared = try XCTUnwrap(Project.starter(.manuscript).files["preamble.tex"]?.text)
        XCTAssertEqual(draft.files["preamble.tex"]?.text, shared)
        XCTAssertTrue(shared.contains("pdfpagelayout=OneColumn"))
        XCTAssertTrue(shared.contains(#"\begin{proof}"#))
        XCTAssertNil(state.sourceNote(for: source))
        XCTAssertEqual(try library.get(study.id).record, study.record)
        let body = try XCTUnwrap(draft.files["sections/introduction.tex"]?.text)
        XCTAssertTrue(body.contains(#"\begin{theorem}"#))
        XCTAssertFalse(body.contains("Theorem."))
        XCTAssertTrue(body.contains(#"T(ax+by)=aT(x)+bT(y)=0."#))
        XCTAssertTrue(body.contains(#"\textbf{closure}"#))
        XCTAssertTrue(body.contains("0+0=0"))
        XCTAssertFalse(body.contains("[["))
        XCTAssertFalse(body.contains("[1]"))
        XCTAssertEqual(body.components(separatedBy: "Linear maps").count, 2)
        XCTAssertTrue(body.contains("p.~2"))
        XCTAssertFalse(body.contains(page.revision))
        XCTAssertFalse(body.contains(#"\end{proof}"#))
        let exchange = Transfer(library: library)
        let markdown = try XCTUnwrap(exchange.contents(study, mode: .original).values.first)
        let text = String(decoding: markdown, as: UTF8.self)
        XCTAssertEqual(text.components(separatedBy: "Linear maps").count, 2)
        XCTAssertFalse(text.contains(page.revision))
        XCTAssertFalse(text.contains("[[R1"))
        XCTAssertFalse(text.contains("Theorem.** **Theorem."))
        let json = try XCTUnwrap(exchange.contents(study, mode: .json).values.first)
        XCTAssertEqual(try Codec.decode(Record.self, json), study.record)
        XCTAssertThrowsError(try library.develop(source, as: .manuscript))
    }

    func testUnmarkedSourcesSurviveExportAndTaggedEquationsUseDisplayMode() throws {
        let source = Saved(record: Record(title: "Relations", content: .source(Source(pages: 3))),
                           revision: "v1", date: .now, author: "Test")
        var state = LibraryState()
        state.current[source.id] = source
        let page = source.reference(page: 2)
        let removed = InlineLink(text: "[[R1]]", label: "Relations · p. 2", targets: [page])
        let note = Note(blocks: [
            Block(text: "Equality is reflexive.", citations: [page], inlineLinks: [removed]),
            Block(role: .code, text: "[[R1]]", citations: [page], inlineLinks: [removed]),
            Block(text: "Equality is symmetric.", citations: [source.reference(page: 3)])
        ])
        var copy = ReadingCopy(in: state)
        let text = copy.note(note)
        XCTAssertTrue(text.contains("Equality is reflexive. [^1]"))
        XCTAssertEqual(text.components(separatedBy: "[^1]").count, 4)
        let renderer = try Handout()
        let body = try renderer.render(note, in: state)
        XCTAssertEqual(body.components(separatedBy: "Relations").count, 2)
        XCTAssertTrue(body.contains("p.~2"))
        XCTAssertTrue(body.contains("p.~3"))
        let equation = Block(role: .equation, text: #"x=x\tag{1}"#)
        let tagged = try renderer.render(Note(blocks: [equation], sources: [page]), in: state)
        XCTAssertTrue(tagged.contains(#"x=x\tag{1}"#))
        XCTAssertTrue(tagged.contains("Relations"))
    }

    func testOnlyTheCurrentSuccessfulBuildOpensForReading() throws {
        func saved(_ record: Record) -> Saved {
            Saved(record: record, revision: UUID().uuidString, date: .now, author: "Test")
        }
        var state = LibraryState()
        let manuscript = saved(try Record.make(kind: .manuscript, title: "Matrices"))
        state.current[manuscript.id] = manuscript
        let source = manuscript.reference(file: "main.tex", line: 2)
        var result = ResultRecord(input: source, source: "", action: "LaTeX build", state: .failed, files: ["manuscript.pdf": "pdf"])
        let failed = saved(Record(title: "Failed", content: .result(result)))
        state.current[failed.id] = failed
        XCTAssertNil(state.readingPDF(for: manuscript, at: nil))
        XCTAssertNil(state.readingPDF(for: failed, at: nil))
        result.state = .completed
        let built = saved(Record(title: "Handout", content: .result(result)))
        state.current[built.id] = built
        XCTAssertEqual(state.readingPDF(for: manuscript, at: nil), "pdf")
        XCTAssertEqual(state.readingPDF(for: built, at: nil), "pdf")
        var sameTitle = built
        sameTitle.record.title = manuscript.title
        state.current[built.id] = sameTitle
        XCTAssertEqual(state.readingList([sameTitle, manuscript, failed]), [manuscript, failed])
        XCTAssertEqual(state.readingList([sameTitle]), [sameTitle])
        state.current[built.id] = built
        XCTAssertEqual(state.readingList([built, manuscript]), [built, manuscript])
        state.conflicts[built.id] = [built]
        XCTAssertNil(state.readingPDF(for: manuscript, at: nil))
        state.conflicts = [:]
        state.waiting[built.id] = ["v2"]
        XCTAssertNil(state.readingPDF(for: manuscript, at: nil))
        XCTAssertNil(state.readingPDF(for: built, at: nil))
        state.waiting = [:]
        XCTAssertNil(state.readingPDF(for: manuscript, at: source))
        state.conflicts[manuscript.id] = [manuscript]
        XCTAssertNil(state.readingPDF(for: built, at: nil))
        XCTAssertNil(state.readingPDF(for: manuscript, at: nil))
        state.conflicts = [:]
        let newer = saved(manuscript.record)
        state.current[newer.id] = newer
        XCTAssertNil(state.readingPDF(for: newer, at: nil))
        XCTAssertNil(state.readingPDF(for: built, at: nil))
        XCTAssertNil(state.readingPDF(for: manuscript, at: nil))
    }

    func testSavedAnswerKeepsCompanionsAndInlineDestinations() throws {
        let a = Reference(record: UUID(), revision: "first", page: 2)
        let b = Reference(record: UUID(), revision: "second", page: 4)
        let links = [InlineLink(text: "[[R1]]", label: "Paper", targets: [a])]
        let turn = Turn(mode: .teach, question: "Why?", answer: "By the definition. [[R1]]", passage: a, companions: [b],
                        status: .finished, provider: "Provider label", inlineLinks: links)
        let chat = Saved(record: Record(title: "Help", content: .conversation(Dialogue(turns: [turn]))),
                         revision: "chat", date: .now, author: "User")
        let saved = turn.answerBlock(in: chat)
        XCTAssertEqual(saved.inlineLinks, links)
        XCTAssertEqual(saved.citations, [a, b, chat.reference(block: turn.id, quote: turn.question)])
        var copy = ReadingCopy(in: LibraryState())
        let text = copy.chat([turn])
        XCTAssertFalse(text.contains(turn.provider))
        XCTAssertTrue(text.contains("Paper · Unavailable"))
    }

    func testMathTitleAndMultipleDestinationsStayLegible() throws {
        let renderer = try Handout()
        XCTAssertEqual(renderer.title(#"The kernel of $T$ & its image"#), #"The kernel of \(T\) \& its image"#)
        XCTAssertEqual(TeX.literal("α ∈ ℝ"), #"\ensuremath{\alpha} \ensuremath{\in} \ensuremath{\R}"#)
        let source = Saved(record: Record(title: "A book", content: .source(Source(pages: 5))),
                           revision: "v1", date: .now, author: "Test")
        var state = LibraryState()
        state.current[source.id] = source
        let parts = [2, 5].map { page in
            let link = InlineLink(text: "[[R1]]", label: "A book · p. \(page)", targets: [source.reference(page: page)])
            return Block(text: "Use the result. [[R1]]", inlineLinks: [link])
        }
        let text = try renderer.render(Note(blocks: parts), in: state)
        XCTAssertEqual(text.components(separatedBy: "A book").count, 2)
        for value in ["reading-1", "reading-2"] {
            XCTAssertTrue(text.contains("\\hyperlink{\(value)}"))
            XCTAssertTrue(text.contains("\\hypertarget{\(value)}"))
        }
        var copy = ReadingCopy(in: state)
        let page2 = Block(text: "Lemma 1, p. 2 [[R1]].", inlineLinks: parts[0].inlineLinks)
        let page5 = Block(text: "Other source, p. 3 [[R1]].", inlineLinks: parts[1].inlineLinks)
        let markdown = copy.note(Note(blocks: [page2, page5]))
        XCTAssertTrue(markdown.contains("Lemma 1 [^1]."))
        XCTAssertTrue(markdown.contains("p. 3 [^2]."))
        XCTAssertEqual(markdown.components(separatedBy: "A book").count, 2)
        var named = page2
        named.inlineLinks?[0].label = "A result"
        var namedCopy = ReadingCopy(in: state)
        XCTAssertTrue(namedCopy.text(named).contains("p. 2 [^1]."))
        state.current[source.id]?.revision = "v2"
        state.admitted[source.id] = ["v1"]
        let old = try renderer.render(Note(blocks: [parts[0]]), in: state)
        XCTAssertTrue(old.contains("Earlier version"))
    }

    func testTheHandoutUsesMarkdownTablesListsCodeAndRealEquations() throws {
        let text = #"""
        ## A two-point distribution

        1. Compare **mean** and variance.
        2. Take $a \in \R$.

        | Value | Probability |
        |:---|---:|
        | $a$ | $1/2$ |
        | $-a$ | $1/2$ |

        $$
        \begin{aligned}
        E[X] &= 0,\\
        E[X^2] &= a^2.
        \end{aligned}
        $$
        """#
        let note = Note(blocks: [Block(text: text), Block(role: .code, text: #"\section{raw 20%} #_"#)])
        let body = try Handout().render(note, in: LibraryState())
        for fragment in [#"\section{A two-point distribution}"#, #"\begin{enumerate}"#, #"\textbf{mean}"#,
                         #"\begin{tabularx}"#, #"\begin{aligned}"#, ##"\textbackslash{}section\{raw~20\%\}~\#\_"##] {
            XCTAssertTrue(body.contains(fragment), fragment)
        }
        XCTAssertThrowsError(try Handout().render(Note(blocks: [Block(role: .equation, text: #"\frac{1}{"#)]), in: LibraryState()))
        XCTAssertThrowsError(try Handout().render(Note(), in: LibraryState()))
    }
}
