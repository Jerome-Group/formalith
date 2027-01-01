import Foundation
import XCTest
@testable import Formalith

final class ReferencePreviewTests: XCTestCase {
    private var folder: URL!
    private var library: Library!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        library = try Library(folder, create: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testPreviewRespondsToTheHoveredParagraphWithoutHidingDifferentMath() throws {
        let body = #"If $H$ is normal in $G$, then $b^{-1}hb\in H$."#
        let block = Block(text: "**Lemma 2.1.** " + body + "\nProof. Apply the definition.")
        let note = try library.save(Record(title: "Conjugation", content: .note(Note(blocks: [block]))))
        let preview = try ReferencePreview.load(note.reference(block: block.id, quote: "Lemma 2.1"), in: library)
        let quote = "Lemma 2.1. " + body
        XCTAssertEqual(preview.presentation(in: quote), .quoted)
        XCTAssertEqual(preview.presentation(in: quote.replacingOccurrences(of: " then", with: "\nthen")), .quoted)
        XCTAssertEqual(preview.presentation(in: "Use Lemma 2.1 here."), .excerpt)
        XCTAssertEqual(preview.presentation(in: "Lemma 2.1."), .excerpt)
        XCTAssertEqual(preview.presentation(in: quote.replacingOccurrences(of: "2.1", with: "2.10")), .excerpt)
        XCTAssertEqual(preview.presentation(in: quote.replacingOccurrences(of: #"\in"#, with: #"\notin"#)), .excerpt)
        XCTAssertEqual(preview.presentation(in: quote.replacingOccurrences(of: "$H$", with: "$h$")), .excerpt)
        XCTAssertEqual(preview.presentation(in: ""), .excerpt)
        XCTAssertEqual(ReferencePreview(text: quote, source: "A", continues: true).presentation(in: quote), .excerpt)
        XCTAssertEqual(ReferencePreview(text: "Lemma 2.1.", source: "A").presentation(in: "Lemma 2.1"), .location)
        XCTAssertEqual(preview.text, "**Lemma 2.1.** " + body)
    }

    func testPreviewUsesVerbatimStatementInOriginalRevisionAndDropsProof() throws {
        let statement = "Lemma 6.1 (Choices). Every panel contains\nq + 1 chambers."
        let original = statement + "\nProof. Here is the argument.\nTheorem 6.2. Another claim."
        let source = Source(filename: "notes.txt", original: try library.vault.put(original.utf8Data), pages: 1)
        let paper = try library.save(Record(title: "First edition", content: .source(source)))
        let ref = paper.reference(page: 1, quote: "Lemma 6.1 (Choices).")
        var replacement = paper.record
        replacement.content.source?.original = try library.vault.put("Other version".utf8Data)
        try library.save(replacement, base: paper.revision)
        let preview = try ReferencePreview.load(ref, in: library)
        XCTAssertEqual(preview.text, statement)
        XCTAssertFalse(preview.continues)
        XCTAssertEqual(try ReferencePreview.load(paper.reference(page: 1, quote: "Lemma 6.1"), in: library).text, statement)
        XCTAssertNil(NamedStatement.passage("Lemma 6.1", in: "Lemma 6.10. A different result."))
        XCTAssertNil(NamedStatement.passage("Lemma 6.1", in: original + "\n" + original))
        XCTAssertNil(NamedStatement.passage("the panel", in: "the panel or the panel"))
        XCTAssertThrowsError(try ReferencePreview.load(paper.reference(page: 1, quote: "Lemma 6.10."), in: library))
        let sample = "Definition 2. A coset is a translate.\nRemark 4. Other."
        XCTAssertEqual(NamedStatement.excerpt(for: "Definition 2.", in: sample).map { String(sample[$0]) },
                       "Definition 2. A coset is a translate.")
        XCTAssertNil(NamedStatement.excerpt(for: "Definition 2.", in: sample + "\n" + sample))
        let sameLine = "Theorem 1. A implies B. Proof. This follows."
        XCTAssertEqual(NamedStatement.excerpt(for: "Theorem 1.", in: sameLine).map { String(sameLine[$0]) },
                       "Theorem 1. A implies B.")
    }

    func testNamedLinkSelectsTheRightStatementWithinOneNoteBlock() throws {
        let block = Block(text: "**Definition 1.** A map.\n\n**Lemma 2.** It is well defined.\nProof. Check both choices.")
        let saved = try library.save(Record(title: "Study", content: .note(Note(blocks: [block]))))
        var index = CitationIndex([saved])
        let link = try XCTUnwrap(index.links(in: "Apply Lemma 2.")?.first?.resolved)
        let preview = try ReferencePreview.load(link, in: library)
        XCTAssertEqual(preview.text, "**Lemma 2.** It is well defined.")
        XCTAssertTrue(preview.typeset)
    }

    func testPreviewFollowsASeparateHeadingToTheSavedStatement() throws {
        let heading = Block(role: .heading, text: "Lemma 6.1 (Cancellation).")
        let body = Block(role: .theorem, text: #"If $ab=ac$ in a group, then $b=c$."#)
        let proof = Block(role: .proof, text: "Multiply by the inverse.")
        let blocks = [heading, body, proof, Block(role: .heading, text: "Theorem 6.2.")]
        let original = try library.save(Record(title: "Groups", content: .note(Note(blocks: blocks))))
        var index = CitationIndex([original])
        let link = try XCTUnwrap(index.links(in: "Apply Lemma 6.1.")?.first?.resolved)
        XCTAssertEqual(link.block, heading.id)
        var edited = original.record
        edited.content.note?.blocks[1].text = "A later statement."
        try library.save(edited, base: original.revision)
        let preview = try ReferencePreview.load(link, in: library)
        XCTAssertEqual(preview.text, heading.text + "\n\n" + body.text)
        XCTAssertEqual(preview.presentation(in: heading.text), .excerpt)
        XCTAssertEqual(preview.presentation(in: heading.text + " " + body.text), .quoted)
        XCTAssertTrue(preview.typeset)
    }

    func testHeadingCanIntroduceADisplayButNeverCrossesProofText() throws {
        let equation = Block(role: .equation, text: #"P^2=P"#)
        for label in ["Definition 3.1.", "Definition 3.1.\nProof. Do not continue."] {
            let heading = Block(role: .heading, text: label)
            let note = try library.save(Record(title: "Projections", content: .note(Note(blocks: [heading, equation]))))
            let preview = try ReferencePreview.load(note.reference(block: heading.id, quote: "Definition 3.1"), in: library)
            XCTAssertEqual(preview.text, label.contains("Proof") ? "Definition 3.1." : label + "\n\n$$\nP^2=P\n$$")
        }
    }

    func testSeparateHeadingStopsBeforeAnotherResultOrProof() throws {
        let heading = Block(role: .heading, text: "Definition 2 (Orbit).")
        for next in [Block(role: .proof, text: "An argument."), Block(role: .code, text: "print(2)"),
                     Block(role: .theorem, text: "An unrelated theorem."), Block(text: "Proof. First step."),
                     Block(text: "Lemma 2.1. Another claim."), Block(role: .heading, text: "Applications")] {
            let note = try library.save(Record(title: "Actions", content: .note(Note(blocks: [heading, next]))))
            let preview = try ReferencePreview.load(note.reference(block: heading.id, quote: "Definition 2"), in: library)
            XCTAssertEqual(preview.presentation(in: ""), .location, next.text)
            XCTAssertEqual(preview.text, heading.text)
        }
        let body = Block(role: .definition, text: "The orbit of a point is the set of its images.\nProof. Omit this.")
        let note = try library.save(Record(title: "Actions", content: .note(Note(blocks: [heading, body]))))
        let value = try ReferencePreview.load(note.reference(block: heading.id, quote: "Definition 2"), in: library)
        XCTAssertEqual(value.text, heading.text + "\n\nThe orbit of a point is the set of its images.")
    }

    func testAStaleHeadingNeverShowsADifferentClaimOrItsProof() throws {
        let block = Block(text: "Lemma 6.10. Every point is fixed.\nProof. See the example.")
        let saved = try library.save(Record(title: "Work", content: .note(Note(blocks: [block]))))
        XCTAssertThrowsError(try ReferencePreview.load(saved.reference(block: block.id, quote: "Lemma 6.1"), in: library))
        XCTAssertEqual(try ReferencePreview.load(saved.ref, in: library).text, "Lemma 6.10. Every point is fixed.")
        let code = Block(role: .code, text: "Lemma 6.1. Program output.")
        let log = try library.save(Record(title: "Log", content: .note(Note(blocks: [code]))))
        var index = CitationIndex([log])
        XCTAssertNil(index.links(in: "Follow Lemma 6.1.")?.first?.resolved)
    }

    func testStatementKeepsItsOwnMarkdownWithoutTheNextHeadingOrProof() throws {
        for statement in ["**Lemma 6.1.** The map is well defined.", "### Lemma 6.1\n\nThe map is well defined.",
                          "**Lemma 6.1**. The map is well defined."] {
            let text = statement + "\n\n**Proof.** Check representatives.\n\n**Lemma 6.2.** Another step."
            let range = try XCTUnwrap(NamedStatement.passage("Lemma 6.1", in: text))
            XCTAssertEqual(String(text[range]), statement)
        }
        let definition = "Definition 1.1. The orbit of x is the set of its images."
        let chapter = definition + "\n2. Examples\nA square has four vertices.\nTheorem 2.1. A result."
        let range = try XCTUnwrap(NamedStatement.passage("Definition 1.1", in: chapter))
        XCTAssertEqual(String(chapter[range]), definition)
    }
}
