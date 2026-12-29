import Foundation
import XCTest
@testable import Formalith

final class CitationTests: XCTestCase {
    private func save(_ title: String, _ content: Content) -> Saved {
        Saved(record: Record(title: title, content: content), revision: UUID().uuidString, date: Date(), author: "You")
    }

    func testPrintedPagesSharedHeadingsAndTwoEditions() throws {
        var book = Source()
        book.pages = 2
        book.units = [SourceUnit(title: "3. Counting", first: 1, last: 2),
                      SourceUnit(title: "4. Normalization", first: 2, last: 2, heading: "4. Normalization")]
        book.printedPages = ["1": "21", "2": "22"]
        let first = save("An example", .source(book))
        let second = save("An example", .source(book))
        let title = "An example, p. 22, §4"
        var index = CitationIndex([first])
        let link = try XCTUnwrap(index.links(in: title)?.first)
        let target = try XCTUnwrap(link.resolved)
        XCTAssertEqual(target, first.reference(page: 2, unit: book.units[1].id))
        XCTAssertEqual(first.readingAnchor(target).quote, "4. Normalization")
        index.add(first, at: target, key: "R1")
        var adjacent = title + " [[R1:p2:s4]]"
        XCTAssertEqual(index.bind(&adjacent), [link])
        XCTAssertEqual(adjacent, title)
        XCTAssertEqual(index.links(in: "An example, p. 2, §4")?.first?.targets, [])
        XCTAssertEqual(index.links(in: "An example, p. 21, §4")?.first?.targets, [])
        index.add(second, at: second.ref, key: "R1")
        XCTAssertEqual(index.links(in: title)?.first?.status(in: LibraryState()), .ambiguous)
        XCTAssertEqual(index.links(in: "[[R1:p2:s4]]")?.first?.resolved?.record, second.id)
        XCTAssertEqual(index.links(in: "[[R9]]")?.first?.targets, [])
        XCTAssertNil(index.links(in: "A different example."))
    }

    func testLegacySourceRequiresAnObservedUniqueHeading() throws {
        let item = save("An old chapter", .source(Source(pages: 2, units: [.init(title: "Introduction", first: 1, last: 1),
                                                                        .init(title: "Counting", first: 2, last: 2)])))
        let page = item.reference(page: 2)
        var index = CitationIndex()
        index.add(item, at: page, key: "R1")
        XCTAssertEqual(index.links(in: "[[R1:p2:s4]]")?.first?.targets, [])
        index.add(item, at: page, key: "R1", passage: "3. Examples\n4. Counting\nA proof.")
        let links = try XCTUnwrap(index.links(in: "*An old chapter*, p. 2, §4. [[R1:p2:s4]]"))
        XCTAssertEqual(links.count, 2)
        XCTAssertTrue(links.allSatisfy { $0.resolved == item.reference(page: 2, quote: "4. Counting") })
        index.add(item, at: page, key: "R1", passage: "4. Similar\n4. Counting\nA different heading.")
        XCTAssertEqual(index.links(in: "[[R1:p2:s4]]")?.first?.targets, [])
    }

    func testBlockRevisionNeverFollowsAnUnrelatedReplacement() throws {
        let theorem = Block(role: .theorem, text: "x = x")
        let proof = Block(role: .proof, text: "By reflexivity.")
        let original = save("A theorem", .note(Note(blocks: [theorem, proof])))
        var index = CitationIndex()
        index.add(original, at: original.ref, key: "R2")
        let link = try XCTUnwrap(index.links(in: "See the proof [[R2:b2]].")?.first)
        XCTAssertEqual(link.resolved, original.reference(block: proof.id))
        let encoded = try JSONEncoder().encode(link)
        var state = LibraryState()
        state.current[original.id] = original
        XCTAssertEqual(link.status(in: state), .current)
        state.current[original.id]?.revision = "next"
        XCTAssertEqual(link.status(in: state), .missing)
        state.admitted[original.id] = [original.revision]
        let reloaded = try JSONDecoder().decode(InlineLink.self, from: encoded)
        XCTAssertEqual(reloaded.status(in: state), .earlier)
        XCTAssertEqual(reloaded.resolved?.revision, original.revision)
        XCTAssertEqual(index.links(in: "[[R2:b3]]")?.first?.targets, [])
    }

    func testDeclarationChatAndRunAreExact() throws {
        let project = Project(language: .lean, root: "Main.lean",
                              files: ["Main.lean": .text("import Lemma"), "Lemma.lean": .text("-- theorem exampleOne\nlemma exampleOne : True := by trivial")],
                              declaration: "exampleOne")
        let lean = save("Lean work", .project(project))
        let turn = Turn(mode: .discuss, question: "Why?", answer: "Because.", status: .finished)
        let chat = save("A question", .conversation(Dialogue(turns: [turn])))
        var index = CitationIndex()
        index.add(lean, at: lean.ref, key: "R1")
        index.add(chat, at: chat.reference(block: turn.id), key: "T1")
        let run = save("A count", .result(ResultRecord(source: "2+2", action: "Calculator", state: .completed, output: "4")))
        index.add(run, at: run.ref, key: "T2")
        let links = try XCTUnwrap(index.links(in: "In exampleOne [[R1]], see also [[T1]] and [[T2]]."))
        XCTAssertEqual(links.first { $0.text == "[[T2]]" }?.resolved, run.ref)
        let target = lean.reference(file: "Lemma.lean", line: 2)
        XCTAssertEqual(links.first { $0.text == "exampleOne" }?.resolved, target)
        XCTAssertEqual(links.first { $0.text == "[[R1]]" }?.resolved, target)
        XCTAssertEqual(links.first { $0.text == "[[T1]]" }?.resolved, chat.reference(block: turn.id))
        XCTAssertFalse(lean.contains(lean.reference(file: "Lemma.lean", line: 3)))
    }
}
