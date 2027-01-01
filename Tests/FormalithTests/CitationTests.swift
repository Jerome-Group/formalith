import Foundation
import WebKit
import XCTest
@testable import Formalith

final class CitationTests: XCTestCase {
    private func save(_ title: String, _ content: Content) -> Saved {
        Saved(record: Record(title: title, content: content), revision: UUID().uuidString, date: Date(), author: "You")
    }

    func testAHeadingNamedLikeItsNoteKeepsOnePreciseDestination() throws {
        for name in ["Exercise 7.8", "Question 6", "Problem 6", "Lemma 2.1"] {
            let block = Block(text: name + ". Identify the missing inclusion.\n\nSolution. Compare both sets.")
            let note = save(name, .note(Note(blocks: [block])))
            let selected = note.reference(block: block.id, quote: block.text)
            var index = CitationIndex([note])
            index.add(note, at: selected, key: "R1")
            for printed in [name, "[\(name)]", "[\(name)](#)"] {
                var answer = "Use \(printed) [[R1]] here."
                let links = try XCTUnwrap(index.bind(&answer))
                XCTAssertEqual(links.count, 1)
                XCTAssertEqual(links.first?.resolved, note.reference(block: block.id, quote: name))
                XCTAssertEqual(answer, "Use \(name) here.")
            }
            var real = "[\(name)](https://example.org/book) [[R1]]"
            _ = index.bind(&real)
            XCTAssertTrue(real.contains("https://example.org/book"))
            let other = save(name, .note(Note(blocks: [block])))
            index.add(other, at: other.ref)
            var ambiguous = "[\(name)] [[R1]]"
            let links = try XCTUnwrap(index.bind(&ambiguous))
            XCTAssertEqual(links.first { $0.text == name }?.targets.count, 2)
            XCTAssertEqual(links.first { $0.text == "[[R1]]" }?.resolved, selected)
            XCTAssertEqual(ambiguous, "[\(name)] [[R1]]")
        }
    }

    func testUnverifiedMarkdownDoesNotHideRealKeysOrCreateLocalLinks() throws {
        let name = "Lemma 2.1"
        let note = save("The map", .note(Note(blocks: [Block(text: "Lemma 2.1. This map is injective.")])))
        var index = CitationIndex()
        index.add(note, at: note.ref, key: "R1")
        for text in ["[Lemma 2.1][lemma] [[R1]]\n\n[lemma]: formalith://record/\(UUID())",
                     "[Lemma 2.1](formalith://record/unknown) [[R1]]"] {
            var body = text
            let links = try XCTUnwrap(index.bind(&body))
            XCTAssertEqual(body, name)
            XCTAssertEqual(links.count, 1)
            XCTAssertEqual(links.first?.resolved?.record, note.id)
        }
        var other = "[Lemma 2.1][book] [[R1]]\n\n[book]: https://example.org"
        _ = index.bind(&other)
        XCTAssertTrue(other.contains("[Lemma 2.1][book]"))
        XCTAssertTrue(other.contains("https://example.org"))
    }

    func testMarkerIdentitySpansSectionsWithoutSendingPrivateReferencesToWebKit() throws {
        let first = Reference(record: UUID(), revision: "private version", page: 2)
        var other = first
        other.page = 3
        var markers = CitationMarkers()
        func links(_ key: String, _ target: Reference) -> [ReadingCitation] {
            [ReadingCitation(InlineLink(text: key, label: "Book", targets: [target]), in: LibraryState())]
        }
        let one = markers.assign(links("[[R1]]", first))
        let two = markers.assign(links("[[R1]]", other))
        let again = markers.assign(links("[[T2]]", first))
        XCTAssertEqual((one + two + again).compactMap(\.marker), [1, 2, 1])
        other.page = 2
        other.revision = "second version"
        XCTAssertEqual(markers.assign(links("[[R1]]", other)).first?.marker, 3)
        let data = String(decoding: try Codec.encode(one), as: UTF8.self)
        XCTAssertFalse(data.contains(first.record.uuidString))
        XCTAssertFalse(data.contains(first.revision))
    }

    func testGroupingLeavesProposalsAndOlderWorkInSight() {
        let items = ["First", "Second", "Third", "Last"].map { save($0, .note(Note())) }
        var state = LibraryState()
        for item in items.dropLast() { state.current[item.id] = item }
        var changes = items.map { Turn.Change($0, reason: "A note") }
        changes[1].kind = .proposal
        let groups = changes.readingGroups(in: state)
        XCTAssertEqual(groups.visible, [changes[1], changes[3]])
        XCTAssertEqual(groups.more, [changes[0], changes[2]])
        XCTAssertEqual(Array(changes.prefix(2)).readingGroups(in: state).visible, Array(changes.prefix(2)))
    }

    func testOnlyAMoreSpecificNameCanStandForAPageKey() throws {
        let ref = Reference(record: UUID(), revision: "one", page: 2, unit: UUID(), printedPage: "17")
        var exact = ref
        exact.quote = "Lemma 3"
        let key = InlineLink(text: "[[R1:p2]]", label: "Book · p. 17", targets: [ref])
        let name = InlineLink(text: "Lemma 3", label: "First lemma", targets: [exact])
        XCTAssertEqual(key.coveringNames(in: [key, name]), ["Lemma 3"])
        for path in [\Reference.revision, \Reference.quote] {
            var other = key
            other.targets[0][keyPath: path] = "different"
            XCTAssertTrue(other.coveringNames(in: [name]).isEmpty)
        }
        var other = key
        other.targets[0].unit = UUID()
        XCTAssertTrue(other.coveringNames(in: [name]).isEmpty)
        other.targets = [exact, ref]
        XCTAssertTrue(other.coveringNames(in: [name]).isEmpty)
        let unavailable = ReadingCitation(key, among: [name], in: LibraryState())
        XCTAssertEqual(unavailable.page, "17")
        XCTAssertTrue(unavailable.coveredBy.isEmpty)
        XCTAssertFalse(String(decoding: try Codec.encode(unavailable), as: UTF8.self).contains(ref.record.uuidString))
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

    func testAnUnverifiedListNumberCanOnlyOpenItsOwnInspectedPage() throws {
        let paper = save("Worked examples", .source(Source(pages: 13, units: [])))
        let page = paper.reference(page: 11)
        var index = CitationIndex()
        index.add(paper, at: page, key: "R3")
        let key = "[[R3:p11:s4]]"
        var answer = "Check the bounds. \(key) Then change the order. [[R3]]"
        let legacy = try XCTUnwrap(index.links(in: answer))
        XCTAssertThrowsError(try index.exact(key))
        XCTAssertNil(legacy.first { $0.text == key }?.resolved)

        let saved = try XCTUnwrap(index.bind(&answer))
        XCTAssertEqual(answer, "Check the bounds. [[R3]] Then change the order. [[R3]]")
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.resolved, page)
        XCTAssertThrowsError(try index.exact(key))

        var state = LibraryState()
        state.current[paper.id] = paper
        let fallback = try XCTUnwrap(legacy.readingCitations(in: state).first { $0.text == key })
        XCTAssertEqual(fallback.status, "Page only")
        XCTAssertEqual(fallback.target.resolved, page)
        XCTAssertTrue(fallback.label.contains("11"))
        XCTAssertFalse(fallback.label.contains("§4"))
        XCTAssertNil(legacy.first { $0.text == key }?.resolved)

        for invalid in ["[[R3:p10:s4]]", "[[R3:s4]]", "[[R3:p11:s4:b1]]", "[[R3:p77:s4]]", "[[R8:p11:s4]]"] {
            var text = "Compare \(invalid) with [[R3]]"
            let bad = try XCTUnwrap(index.bind(&text))
            XCTAssertTrue(text.contains(invalid))
            XCTAssertNil(bad.readingCitations(in: state).first { $0.text == invalid }?.target.resolved)
        }
        let isolated = try XCTUnwrap(legacy.first { $0.text == key })
        XCTAssertNil([isolated].readingCitations(in: state).first?.target.resolved)
        XCTAssertNil(legacy.readingCitations(in: LibraryState()).first { $0.text == key }?.target.resolved)
        let extra = InlineLink(text: "[[R3]]", label: "Other", targets: [paper.reference(page: 10)])
        XCTAssertNil((legacy + [extra]).readingCitations(in: state).first { $0.text == key }?.target.resolved)
    }

    func testKnownSectionOnADifferentPageMustRemainUnresolved() throws {
        let unit = SourceUnit(title: "4. Symmetry", first: 3, last: 4)
        let paper = save("Worked examples", .source(Source(pages: 13, units: [unit])))
        var index = CitationIndex()
        index.add(paper, at: paper.reference(page: 11), key: "R3")
        let key = "[[R3:p11:s4]]"
        var body = "Wrong section \(key), correct page [[R3]]."
        let links = try XCTUnwrap(index.bind(&body))
        XCTAssertTrue(body.contains(key))
        var state = LibraryState()
        state.current[paper.id] = paper
        XCTAssertNil(links.readingCitations(in: state).first { $0.text == key }?.target.resolved)
    }

    func testObservedSubsectionsAndNamedResultsWithinPartialOutlines() throws {
        let section = SourceUnit(title: "6. Generators", first: 8, last: 11)
        let other = SourceUnit(title: "Lemma 6.1 · A panel", first: 9, last: 9)
        let last = SourceUnit(title: "7. Examples", first: 11, last: 12)
        let book = save("Sample paper", .source(Source(pages: 12, units: [section, other, last])))
        var index = CitationIndex()
        index.add(book, at: book.reference(page: 9), key: "R1", passage: "Lemma 6.1 (Choices). Delete a step.")
        index.add(book, at: book.reference(page: 10), key: "R2",
                  passage: "6.1. A presentation.\nTheorem 6.3 (Spanning). Every word reduces.\nSee Theorem 6.4.")
        let links = try XCTUnwrap(index.links(in: "Sample paper [[R2:p10:s6.1]]. Theorem 6.3 uses Lemma 6.1, not Theorem 6.4."))
        func target(_ name: String) -> Reference? { links.first { $0.text == name }?.resolved }
        XCTAssertEqual(target("Sample paper"), book.ref)
        XCTAssertEqual(target("[[R2:p10:s6.1]]"), book.reference(page: 10, unit: section.id, quote: "6.1. A presentation."))
        XCTAssertEqual(target("Theorem 6.3")?.page, 10)
        XCTAssertEqual(target("Theorem 6.3")?.quote, "Theorem 6.3 (Spanning).")
        XCTAssertEqual(target("Lemma 6.1")?.unit, other.id)
        XCTAssertNil(target("Theorem 6.4"))
        XCTAssertEqual(index.links(in: "[[R1:p9:s6.1]]")?.first?.targets, [])
        XCTAssertNil(index.links(in: "Theorem 6.30"))
        index.add(book, at: book.reference(page: 12), key: "R3", passage: "6.1. A false heading.")
        XCTAssertEqual(index.links(in: "[[R3:p12:s6.1]]")?.first?.targets, [])
        let second = save(book.title, book.record.content)
        index.add(second, at: second.reference(page: 10), key: "R4", passage: "Theorem 6.3 (Other).")
        XCTAssertEqual(index.links(in: "Theorem 6.3")?.first?.targets.count, 2)
    }

    func testNamedResultsBindAbbreviationsAndNoteBlocksWithoutMatchingMentions() throws {
        let definition = Block(role: .definition, text: "Definition 4.1. A coset is a translate.")
        let note = save("Class notes", .note(Note(blocks: [definition, Block(text: "See Lemma 2.2.") ])))
        let paper = save("Paper", .source(Source(pages: 1)))
        var index = CitationIndex([note])
        index.add(paper, at: paper.reference(page: 1), key: "R1",
                  passage: "See Lemma 2.2.\nLemma 6.1 (Panels). A panel has q + 1 chambers.\nProof. Count.")
        let links = try XCTUnwrap(index.links(in: "Use Lem. 6.1, definition 4.1 and Lemma 2.2."))
        XCTAssertEqual(links.first { $0.text == "Lem. 6.1" }?.resolved?.quote, "Lemma 6.1 (Panels).")
        XCTAssertEqual(links.first { $0.text == "definition 4.1" }?.resolved, note.reference(block: definition.id, quote: "Definition 4.1"))
        XCTAssertNil(links.first { $0.text == "Lemma 2.2" })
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

    func testPaperTitleAndDiscussionHistoryKeepTheirSeparateDestinations() throws {
        let name = "Spring Paper"
        let paper = save(name, .source(Source(pages: 4, units: [])))
        let first = Turn(mode: .discuss, question: "Check the sign", answer: "Read the normal.", status: .finished)
        let second = Turn(mode: .discuss, question: "Why?", answer: "Use the rim.", status: .finished)
        let chat = save(name, .conversation(Dialogue(turns: [first, second])))
        var index = CitationIndex([paper])
        index.add(paper, at: paper.reference(page: 3), key: "R1")
        index.add(chat, at: chat.reference(block: first.id), key: "H1")
        index.add(chat, at: chat.reference(block: second.id), key: "H2")
        let links = try XCTUnwrap(index.links(in: "Spring Paper [[R1]]. Compare [[H1]] with [[H2]]."))
        let title = try XCTUnwrap(links.first { $0.text == name })
        XCTAssertEqual(title.targets, [paper.ref, chat.ref])
        XCTAssertEqual(links.first { $0.text == "[[H1]]" }?.resolved, chat.reference(block: first.id))
        XCTAssertEqual(links.first { $0.text == "[[H2]]" }?.resolved, chat.reference(block: second.id))
    }

    func testOldAmbiguousTitlesCanOnlyUseAUniqueCurrentPageOfThatPaper() throws {
        let name = "Autumn Paper"
        let paper = save(name, .source(Source(pages: 4, units: [])))
        let unrelated = save("Other paper", .source(Source(pages: 5, units: [])))
        let chat = save(name, .conversation(Dialogue(turns: [])))
        var state = LibraryState()
        for item in [paper, unrelated, chat] { state.current[item.id] = item }
        let title = InlineLink(text: name, label: name, targets: [paper.ref, chat.ref])
        func link(_ text: String, _ ref: Reference) -> InlineLink {
            InlineLink(text: text, label: name, targets: [ref])
        }
        let page = link("[[R1]]", paper.reference(page: 3))
        let exercise = link("Question 6", paper.reference(page: 3, quote: "Question 6"))
        let others = [link("[[R2]]", unrelated.reference(page: 3)), link("[[H1]]", chat.ref),
                      link("[[R3]]", paper.ref), link("[[R4]]", paper.reference(page: 9)),
                      link("Notes", paper.reference(page: 3))]
        let links = [title, page, exercise] + others
        let citation = try XCTUnwrap(links.readingCitations(in: state).first)
        XCTAssertEqual(citation.qualifiedBy, ["[[R1]]", "Question 6"])
        XCTAssertEqual(citation.target, title)
        XCTAssertEqual(citation.status, InlineLink.Status.ambiguous.rawValue)
        XCTAssertEqual(title.pageQualifiers(in: [page, page], state: state), [])
        var lemma = title
        lemma.text = "Lemma 3"
        XCTAssertEqual(lemma.pageQualifiers(in: links, state: state), [])
        let text = String(decoding: try Codec.encode(citation), as: UTF8.self)
        XCTAssertTrue(text.contains("qualifiedBy"))
        XCTAssertFalse(text.contains(paper.id.uuidString))
        state.current.removeValue(forKey: paper.id)
        XCTAssertEqual(title.pageQualifiers(in: links, state: state), [])
    }

    @MainActor func testThePageOnlyQualifiesTheAdjacentTitleInTheReader() async throws {
        let name = "Spring Paper"
        let paper = save(name, .source(Source(pages: 4, units: [])))
        let other = save("Another paper", .source(Source(pages: 4, units: [])))
        let chat = save(name, .conversation(Dialogue(turns: [])))
        var state = LibraryState()
        for item in [paper, other, chat] { state.current[item.id] = item }
        let links = [
            InlineLink(text: name, label: name, targets: [paper.ref, chat.ref]),
            InlineLink(text: "[[R1]]", label: "Page 3", targets: [paper.reference(page: 3)]),
            InlineLink(text: "Question 6", label: "Question 6", targets: [paper.reference(page: 3)]),
            InlineLink(text: "[[R2]]", label: "Page 2", targets: [other.reference(page: 2)])
        ]
        let encoded = try Codec.encode(links.readingCitations(in: state))
        let script = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/Math/citations.js")
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 314, height: 500))
        let result = try await web.callAsyncJavaScript(try String(contentsOf: script, encoding: .utf8) + #"""

        const root = document.createElement("div");
        root.innerHTML = "<p>Spring Paper [[R1]]. Spring Paper alone.</p>" +
          "<h3><strong>Spring Paper</strong> [[R1]]</h3>" +
          "<p>Spring Paper, Question 6.</p><p>Spring Paper [[R2]].</p>" +
          "<p>Spring Paper elsewhere [[R1]].</p>";
        const clicks = [], previews = [];
        window.previewCitation = (_, text) => previews.push(text);
        linkCitations(root, links, value => clicks.push(value));
        numberCitations(root);
        for (const button of root.querySelectorAll('button')) {
          button.dispatchEvent(new Event('pointerenter'));
          button.click();
        }
        return [clicks.join('|'), previews.join('|'), root.firstChild.textContent, root.querySelector('h3').textContent];
        """#, arguments: ["links": try JSONSerialization.jsonObject(with: encoded)], in: nil, contentWorld: .page)
        XCTAssertEqual(result as? [String], [
            "[[R1]]|Spring Paper|[[R1]]|Question 6|Spring Paper|[[R2]]|Spring Paper|[[R1]]",
            "[[R1]]|[[R1]]|Question 6|[[R2]]|[[R1]]",
            "Spring Paper. Spring Paper ▾ alone.", "Spring Paper"
        ])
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
