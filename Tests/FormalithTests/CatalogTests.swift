import AppKit
import Foundation
import PDFKit
import Vault
import XCTest
@testable import Formalith

final class CatalogTests: XCTestCase {
    @MainActor
    func testWideReaderKeepsOnePageEvenWhenPDFKitRequestsASpread() async throws {
        let reader = ReaderController()
        let view = CapturePDF(frame: CGRect(x: 0, y: 0, width: 1400, height: 940))
        let document = PDFDocument()
        for index in 0..<4 { document.insert(PDFPage(), at: index) }
        reader.connect(view)
        reader.document = document
        XCTAssertNil(ReadingFit(rawValue: "Two pages"))
        view.displayMode = .twoUp
        XCTAssertEqual(view.displayMode, .singlePage)
        view.displayMode = .twoUpContinuous
        XCTAssertEqual(view.displayMode, .singlePageContinuous)
        view.displaysAsBook = false
        view.document = document
        defer { reader.disconnect(view) }
        reader.go(2)
        let third = try XCTUnwrap(document.page(at: 2))
        let destination = PDFDestination(page: third, at: third.pageRect(fromTopLeft: .zero).origin)
        view.perform(PDFActionGoTo(destination: destination))
        XCTAssertEqual(reader.page, 3)
        reader.back()
        XCTAssertEqual(reader.page, 2)
        reader.forward()
        XCTAssertEqual(reader.page, 3)
        reader.back()
        reader.go(4)
        XCTAssertFalse(reader.canGoForward)
        reader.back()
        XCTAssertEqual(reader.page, 2)
    }

    func testPaperFollowsAppearanceUnlessOverridden() {
        XCTAssertFalse(PDFPaper.automatic.isDark(in: .light))
        XCTAssertTrue(PDFPaper.automatic.isDark(in: .dark))
        XCTAssertFalse(PDFPaper.original.isDark(in: .dark))
        XCTAssertTrue(PDFPaper.dark.isDark(in: .light))
    }

    func testSharedPagesEndAtTheNextHeadingWithoutExtendingEarlierUnits() throws {
        let pages = [["1. Statements", "A"], ["Title", "B", "2. Proof", "C"], ["Title", "D", "3. Exercises", "E"]]
        let outline = ["1. Statements", "2. Proof", "3. Exercises"].enumerated().map {
            SourceUnit(title: $0.element, first: $0.offset + 1, last: $0.offset + 1)
        }
        let units = PDFStructure(pages: pages).units(outline: outline, count: 3)
        XCTAssertEqual(units.map(\.last), [2, 3, 3])
        let page = pages[1].joined(separator: "\n")
        XCTAssertEqual(units[0].passage(page, on: 2), "Title\nB")
        XCTAssertEqual(units[1].passage(page, on: 2), "2. Proof\nC")
        var source = Source()
        source.units = units
        XCTAssertNil(source.uniqueUnit(on: 2))
        XCTAssertEqual(source.uniqueUnit(on: 2, preferred: units[1].id), units[1])
        XCTAssertEqual(source.passageUnit(on: 2, quote: "B", text: page), units[0].id)
        XCTAssertEqual(source.passageUnit(on: 2, quote: "C", text: page), units[1].id)
        XCTAssertNil(source.passageUnit(on: 2, quote: "B\n2. Proof", text: page))
        XCTAssertNil(source.passageUnit(on: 2, quote: "", text: page))
        XCTAssertNil(source.passageUnit(on: 2, quote: "B", text: page + "\nB"))
    }

    func testFallbackHeadingsFollowSectionOrderAndAllowATerminalPeriod() {
        let pages = [["1. Introduction", "More"], ["2. Examples", "0. This completes the proof of the"],
                     ["Body", "x", "3. The dihedral group.", "More"], ["4. The symmetric group"]]
        let units = PDFStructure(pages: pages).units(outline: [], count: pages.count)
        XCTAssertEqual(units.map(\.title), ["1. Introduction", "2. Examples", "3. The dihedral group.", "4. The symmetric group"])
        XCTAssertEqual(units.map(\.first), [1, 2, 3, 4])
        XCTAssertEqual(units[1].until, "3. The dihedral group.")
        let numbered = [["0. Notation", "9. This is a sentence."], ["1. Basics"], ["1.2 Bases"], ["1.10 Maps"]]
        XCTAssertEqual(PDFStructure(pages: numbered).units(outline: [], count: 4).map(\.first), [1, 2, 3, 4])
    }

    func testPrintedPageEvidenceAndNumberedHeadings() {
        let pages = [["A first chapter", "41"], ["42 CHAPTER", "1.1 Rings", "2. Therefore,", "Something."],
                     ["CHAPTER 43", "More text", "1.2 Fields", "An example."], ["44 CHAPTER", "More"]]
        let book = PDFStructure(pages: pages)
        XCTAssertEqual(book.labels?["1"], "41")
        XCTAssertEqual(book.labels?["3"], "43")
        XCTAssertEqual(book.units(outline: [], count: 4).map(\.title), ["1.1 Rings", "1.2 Fields"])
        XCTAssertNil(PDFStructure(pages: [pages[0], pages[1], ["x"], ["y"]]).labels)
    }

    func testPDFIntakePreservesOriginalAndOutlinePagesInLibrary() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace.folder) }
        let filename = "Supplied group theory lecture.pdf"
        let input = workspace.folder.appendingPathComponent(filename)
        let bytes = makePDF()
        try bytes.write(to: input)

        let records = try Catalog.importFile(input, into: workspace.library.vault, kind: .lecture)
        let record = try XCTUnwrap(records.first)
        let saved = try workspace.library.save(record)
        let reloaded = try workspace.library.get(saved.id).record
        let source = try information(in: reloaded)
        XCTAssertEqual(reloaded.title, "Group theory lecture notes")
        XCTAssertEqual(source.filename, filename)
        XCTAssertEqual(source.authors, "Ada Example")
        XCTAssertEqual(source.doi, "10.1234/groups")
        XCTAssertEqual(source.rights, .unknown)
        XCTAssertEqual(source.pages, 4)
        XCTAssertEqual(source.units.map(\.title), ["Groups", "Groups › Examples", "Quotients"])
        XCTAssertEqual(source.units.map(\.first), [1, 2, 3])
        XCTAssertEqual(source.units.map(\.last), [2, 2, 4])
        XCTAssertEqual(try source.original.map(workspace.library.vault.data), bytes)
        XCTAssertTrue(source.provenance.contains(bytes.digest))
        XCTAssertTrue(reloaded.tags.contains("algebra"))
        let alias = try Catalog.exportFilename(for: reloaded)
        XCTAssertEqual(alias, try Catalog.exportFilename(for: record))
        XCTAssertTrue(alias.hasPrefix("lecture_group-theory-lecture-notes_v1_"))
        XCTAssertTrue(alias.hasSuffix(".pdf"))
        XCTAssertNotEqual(alias, try Catalog.exportFilename(for: Record(title: reloaded.title, content: reloaded.content)))
        XCTAssertThrowsError(try Catalog.importFile(workspace.folder, into: workspace.library.vault))
    }

    func testBibliographyRoundTripPreservesPublicationDetailsAndSeparatesCitationAsset() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace.folder) }
        let input = workspace.folder.appendingPathComponent("collection.bib")
        let fixture = #"""
        @string{j = "Algebra " # "Letters"}
        @article{doe2024,
          title={On {Hecke} algebras and \{flags\}},
          author={Doe, Jane and Coe, John}, year=2024, journal=j, volume=8, number=2,
          pages={12--20}, doi={https://doi.org/10.1234/FLAGS}, issn={1234-5678},
          abstract="Algebraic examples with {nested \"quotation\"}.",
          keywords={groups, flags}
        }
        @book{another, title = {A textbook}, isbn = {1234567890123}, editor = "E, Editor"}
        """#.utf8Data
        try fixture.write(to: input)

        let records = try Catalog.importFile(input, into: workspace.library.vault)
        XCTAssertEqual(records.count, 2)
        let record = records[0]
        let source = try information(in: record)
        XCTAssertNil(source.original)
        XCTAssertEqual(source.access, "Metadata only")
        XCTAssertEqual(try source.citationAsset.map(workspace.library.vault.data), fixture)
        XCTAssertEqual(record.assets, [fixture.digest])
        XCTAssertEqual(record.title, "On Hecke algebras and {flags}")
        XCTAssertEqual(source.bibliography?.container, "Algebra Letters")
        XCTAssertEqual(source.doi, "10.1234/flags")
        XCTAssertEqual(source.authors, "Doe, Jane and Coe, John")
        XCTAssertEqual(source.year, "2024")
        XCTAssertEqual(source.bibliography?.volume, "8")
        XCTAssertEqual(source.bibliography?.issue, "2")
        XCTAssertEqual(source.bibliography?.pages, "12--20")
        XCTAssertEqual(source.bibliography?.issn, "1234-5678")
        XCTAssertEqual(try information(in: records[1]).type, .textbook)

        for format in Catalog.BibliographyFormat.allCases {
            let representation = try Catalog.export(records, as: format)
            let roundTrip = try Catalog.importBibliography(representation, as: format, locator: "fixture")
            XCTAssertEqual(roundTrip.map(\.title), records.map(\.title))
            XCTAssertEqual(try information(in: roundTrip[0]).bibliography, source.bibliography)
            XCTAssertEqual(try information(in: roundTrip[1]).bibliography, try information(in: records[1]).bibliography)
            XCTAssertEqual(try information(in: roundTrip[0]).authors, source.authors)
        }

        XCTAssertThrowsError(try Catalog.importBibliography("@article{x, title={broken}".utf8Data, as: .bibtex, locator: "fixture"))
        XCTAssertThrowsError(try Catalog.importBibliography("TY  - JOUR\nTI  - broken".utf8Data, as: .ris, locator: "fixture"))
    }

    func testMarkdownKeepsUploadedBytesAndSeparatesObservedFromInferredFields() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace.folder) }
        let input = workspace.folder.appendingPathComponent("lecture_notes.md")
        let bytes = "# Lecture notes on probability\n\nDOI: 10.5072/notes.\n".utf8Data
        try bytes.write(to: input)
        let record = try XCTUnwrap(Catalog.importFile(input, into: workspace.library.vault).first)
        let source = try information(in: record)
        XCTAssertEqual(record.title, "Lecture notes on probability")
        XCTAssertEqual(source.type, .lecture)
        XCTAssertEqual(source.doi, "10.5072/notes")
        XCTAssertEqual(record.tags, ["probability"])
        XCTAssertEqual(try source.original.map(workspace.library.vault.data), bytes)
        XCTAssertTrue(source.catalogEvidence?.contains { $0.basis == .inferred && $0.fields.contains("doi") } == true)
    }

    func testImportedTextIsOneReadingInTheTutorAndInPreview() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace.folder) }
        let library = workspace.library
        for ext in ["md", "txt", "TeX", "rst"] {
            let input = workspace.folder.appendingPathComponent("Reference.\(ext)")
            let text = "Lemma 2. The empty sum is zero.\n\nProof. Use the additive identity."
            try text.utf8Data.write(to: input)
            let item = try library.save(XCTUnwrap(Catalog.importFile(input, into: library.vault).first))
            let state = try library.read()
            let selected = item.reference(page: 1)
            let manifest = try ContextRequest(selection: selected).assemble(in: library, state: state)
            XCTAssertEqual(manifest.rows.first?.text, text)
            XCTAssertTrue(item.contains(selected))
            let index = manifest.index(library: library, state: state)
            XCTAssertEqual(try index.exact("[[R1]]"), selected)
            XCTAssertEqual(try index.exact("[[R1:p1]]"), selected)
            XCTAssertEqual(state.shortcut(selected), selected)
            let preview = try ReferencePreview.load(selected, in: library)
            XCTAssertTrue(preview.text.contains("empty sum"))
            XCTAssertTrue(preview.typeset)
            XCTAssertThrowsError(try index.exact("[[R1:p2]]"))
            XCTAssertFalse(item.contains(item.reference(page: 2)))
            var wrong = selected
            wrong.sourceDigest = String(repeating: "a", count: 64)
            XCTAssertFalse(item.contains(wrong))
        }
    }

    func testUnpagedCatalogAndBinaryFilesDoNotInventPageOne() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace.folder) }
        for name in ["", "empty.pdf", "archive.epub", "catalog.md"] {
            var source = Source()
            source.filename = name
            if !name.isEmpty && name != "catalog.md" { source.original = String(repeating: "a", count: 64) }
            let saved = Saved(record: Record(title: "Catalog", content: .source(source)),
                              revision: UUID().uuidString, date: Date(), author: "Catalog")
            XCTAssertFalse(saved.contains(saved.reference(page: 1)))
            XCTAssertTrue(saved.pageTargets(number: 1, physical: true, section: nil).isEmpty)
        }
    }

    func testCrossrefDoesNotTreatTextMiningOrDifferentVersionAsDownloadPermission() throws {
        let response = #"""
        {"message":{"items":[
          {"DOI":"10.1234/oa","title":["Algebra &amp; geometry"],"type":"journal-article",
           "author":[{"given":"Jane","family":"Doe"}],"published":{"date-parts":[[2023,2]]},
           "container-title":["Geometry Letters"],"publisher":"Scholarly press",
           "license":[{"URL":"https://creativecommons.org/licenses/by/4.0/","content-version":"vor","delay-in-days":0}],
           "link":[{"URL":"https://journals.example.org/open.pdf","content-version":"vor","content-type":"application/pdf"}]},
          {"DOI":"10.1234/other","title":["Restricted"],"type":"journal-article","issued":{"date-parts":[[null]]},
           "license":[{"URL":"https://creativecommons.org/licenses/by/4.0/","content-version":"am","delay-in-days":0}],
           "link":[{"URL":"https://journals.example.org/restricted.pdf","content-version":"vor","content-type":"application/pdf"},
                   {"URL":"https://journals.example.org/mining.pdf","content-version":"am","content-type":"application/pdf","intended-application":"text-mining"},
                   {"URL":"http://journals.example.org/insecure.pdf","content-version":"am","content-type":"application/pdf"}]}
        ]}}
        """#.utf8Data
        let results = try Catalog.crossrefRecords(response)
        XCTAssertEqual(results.count, 2)
        let open = try information(in: results[0])
        let restricted = try information(in: results[1])
        XCTAssertEqual(results[0].title, "Algebra & geometry")
        XCTAssertEqual(open.openPDF, "https://journals.example.org/open.pdf")
        XCTAssertEqual(open.rights, .openAccess)
        XCTAssertEqual(open.bibliography?.container, "Geometry Letters")
        XCTAssertEqual(open.authors, "Doe, Jane")
        XCTAssertEqual(open.year, "2023")
        XCTAssertNil(open.original)
        XCTAssertNil(restricted.openPDF)
        XCTAssertEqual(restricted.rights, .unknown)
        XCTAssertNil(restricted.original)
        XCTAssertEqual(restricted.year, "")
    }

    func testArXivVersionAndPublicAccessAreIndependentOfReuseLicense() throws {
        let payload = #"""
        <feed xmlns="http://www.w3.org/2005/Atom" xmlns:arxiv="http://arxiv.org/schemas/atom">
          <entry>
            <id>http://arxiv.org/abs/math/0301234v2</id>
            <title>  Homology &amp; examples </title>
            <published>2003-01-01T00:00:00Z</published>
            <summary> The abstract. </summary><author><name>Ada Example</name></author>
            <link href="https://arxiv.org/pdf/math/0301234v2" title="pdf" type="application/pdf"/>
            <category term="math.AT"/>
            <arxiv:doi>10.1234/homology</arxiv:doi>
          </entry>
          <entry>
            <id>http://arxiv.org/abs/2301.01234v2</id><title>Different version</title>
            <link href="https://arxiv.org/pdf/2301.01234v1" title="pdf" type="application/pdf"/>
          </entry>
        </feed>
        """#.utf8Data
        let records = try Catalog.arxivRecords(payload)
        XCTAssertEqual(records.count, 2)
        let first = try information(in: records[0])
        XCTAssertEqual(records[0].title, "Homology & examples")
        XCTAssertEqual(records[0].tags, ["topology", "math.AT"])
        XCTAssertEqual(first.rights, .openAccess)
        XCTAssertEqual(first.licence, "")
        XCTAssertEqual(first.openPDF, "https://arxiv.org/pdf/math/0301234v2")
        XCTAssertEqual(first.url, "https://arxiv.org/abs/math/0301234v2")
        XCTAssertEqual(first.doi, "10.1234/homology")
        XCTAssertNil(first.original)
        XCTAssertNil(try information(in: records[1]).openPDF)
    }

    func testDOIEnrichmentRefusesMismatchedIdentityAndPreservesUserData() throws {
        var local = Source()
        local.doi = "DOI:10.1234/EXAMPLE"
        local.authors = "Author supplied by user"
        local.provenance = "User-entered source"
        var remote = Source()
        remote.doi = "10.1234/example"
        remote.authors = "Remote metadata"
        remote.year = "2025"
        remote.provenance = "Crossref record"
        let item = Record(title: "An introduction to group theory", content: .source(local))
        let unrelated = Record(title: "A result in differential equations", content: .source(remote))
        XCTAssertThrowsError(try Catalog.mergeDOILookup(item, hit: unrelated))
        let hit = Record(title: "An Introduction to Group Theory!", content: .source(remote))
        let revised = try Catalog.mergeDOILookup(item, hit: hit)
        XCTAssertEqual(revised.id, item.id)
        XCTAssertEqual(revised.title, item.title)
        let source = try information(in: revised)
        XCTAssertEqual(source.authors, local.authors)
        XCTAssertEqual(source.doi, remote.doi)
        XCTAssertEqual(source.year, "2025")
        XCTAssertEqual(source.provenance, "User-entered source\nCrossref record")
        XCTAssertEqual(try Catalog.mergeDOILookup(revised, hit: hit), revised)
        remote.doi = "10.1234/wrong"
        XCTAssertThrowsError(try Catalog.mergeDOILookup(item, hit: Record(title: item.title, content: .source(remote))))
    }

    func testProtectedAndNonPublicLinksCannotEnterDownloadPath() async throws {
        for invalid in ["http://arxiv.org/pdf/test", "https://localhost/test", "https://127.0.0.1/test",
                        "https://[::1]/test", "https://user@arxiv.org/pdf/test", "https://arxiv.org:8443/pdf/test"] {
            XCTAssertFalse(CatalogHTTP.isPublicHTTPS(try XCTUnwrap(URL(string: invalid))))
        }
        XCTAssertTrue(CatalogHTTP.isPublicHTTPS(try XCTUnwrap(URL(string: "https://arxiv.org/pdf/test"))))

        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace.folder) }
        var source = Source()
        source.openPDF = "https://arxiv.org/pdf/test"
        source.rights = .openAccess
        let record = Record(title: "An unevidenced link", content: .source(source))
        do {
            _ = try await Catalog.downloadPDF(for: record, into: workspace.library.vault)
            XCTFail("The path fetched a PDF without provider evidence.")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("advertised open-access PDF"))
        }
        XCTAssertTrue(try workspace.library.read().active.isEmpty)
    }

    func testMSCQuotedTableSearchAndSuggestions() throws {
        let bytes = [
            "code\ttext\tdescription",
            "\"20-XX\"\t\"Group theory\"\t\"Group theory\"",
            "\"20Cxx\"\t\"Representation theory of groups\"\t\"Representations\"",
            "\"20C08\"\t\"Hecke algebras\"\t\"Structures with \"\"parameters\"\" and\ta quoted tab\"",
            "\"54-XX\"\t\"General topology\"\t\"General topology\"",
        ].joined(separator: "\r\n").utf8Data
        let catalog = try MSCCatalog(data: bytes)
        XCTAssertEqual(catalog.search("").map(\.code), ["20-XX", "54-XX"])
        XCTAssertEqual(catalog.search("20c").map(\.code), ["20C08", "20Cxx"])
        XCTAssertEqual(catalog.search("Hecke").map(\.code), ["20C08"])
        XCTAssertEqual(catalog.search("quoted tab").first?.code, "20C08")
        XCTAssertEqual(catalog["20C08"]?.parentCode, "20Cxx")
        XCTAssertEqual(catalog["20C08"]?.description, "Structures with \"parameters\" and\ta quoted tab")
        let record = Record(title: "Hecke algebras over finite fields", content: .source(Source()))
        XCTAssertEqual(catalog.suggest(for: record).first?.code, "20C08")
        XCTAssertThrowsError(try MSCCatalog(data: "code\ttext\tdescription\n20C08\t\"unfinished".utf8Data))
        let legacy = Data("code\ttext\tdescription\n03F40\tG".utf8) + Data([0xf6]) + Data("del numberings\tNumberings\n".utf8)
        XCTAssertEqual(try MSCCatalog(data: legacy)["03F40"]?.title, "Gödel numberings")
    }

    private func information(in record: Record) throws -> Source {
        guard case .source(let info) = record.content else { throw Problem.message("Expected a source.") }
        return info
    }

    private func makeWorkspace() throws -> (folder: URL, library: Library) {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let folder = root.appendingPathComponent(".build/catalog-tests", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (folder, try Library(folder.appendingPathComponent("workspace"), create: true))
    }

    func testPlanQuestionPreservesAllPagesAndOpensTheExactAnswerMarker() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace.folder) }
        let library = workspace.library
        let url = workspace.folder.appendingPathComponent("Slides.pdf")
        try makePDF().write(to: url)
        let record = try XCTUnwrap(Catalog.importFile(url, into: library.vault, kind: .lecture).first)
        let paper = try library.save(record)
        let images = try library.pageImages(paper.reference(page: 2), through: 4)
        let id = UUID()
        let draft = Turn(mode: .teach, question: "Explain each of these.", passage: images.first,
                         companions: images.rest, status: .finished, chatID: id)
        let prior = Turn(mode: .teach, question: "Last week", answer: "Earlier [[R2]] and [[T3:p5]].",
                         status: .finished, chatID: id)
        let chat = try library.save(Record(id: id, title: "Reading",
                                           content: .conversation(Dialogue(turns: [prior, draft]))))
        let lesson = try library.planLesson(draft, in: chat)
        let choice = PlanModel(slug: "gpt-6.2-sol", display_name: "Sol", visibility: "list")
        let request = try lesson.prompt.request(model: choice, token: "test")
        let data = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let messages = try XCTUnwrap(json["input"] as? [[String: Any]])
        let previous = try XCTUnwrap(messages[1]["content"] as? String)
        XCTAssertFalse(previous.contains("[["))
        let parts = try XCTUnwrap(messages.last?["content"] as? [[String: String]])
        XCTAssertEqual(parts.compactMap { $0["type"] }, Array(repeating: ["input_text", "input_image"], count: 3).flatMap { $0 } + ["input_text"])
        for (i, ref) in draft.readings.enumerated() {
            let text = try XCTUnwrap(parts[i * 2]["text"])
            XCTAssertTrue(text.contains("[[R\(i + 1)]]"))
            XCTAssertTrue(text.contains("PDF page \(i + 2)"))
            let bytes = try library.vault.data(XCTUnwrap(ref.region?.snapshot))
            XCTAssertEqual(parts[i * 2 + 1]["image_url"], "data:image/png;base64," + bytes.base64EncodedString())
        }
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains(paper.id.uuidString))
        var changed = draft
        changed.companions = Array(images.rest.reversed())
        XCTAssertThrowsError(try library.planLesson(changed, in: chat))

        let response = PlanAnswer(text: "Check the last page [[R3]]. Do not infer the first page [[R1:p1]].", model: choice.id, usage: nil)
        let saved = try library.savePlanAnswer(response, for: lesson, seconds: 12)
        let final = try XCTUnwrap(saved.record.content.conversation?.turns.last)
        XCTAssertEqual(final.inlineLinks?.compactMap(\.resolved), images.rest.last.map { [$0] })
        XCTAssertFalse(final.inlineLinks?.contains { $0.resolved?.page == 1 } ?? false)
        XCTAssertEqual(final.readings, draft.readings)
        XCTAssertEqual(Array(final.context.prefix(3)), draft.readings)
    }

    func testAnEditedExcerptReplacesItsImageAndUnsupportedCompanionsNeverDisappear() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace.folder) }
        let library = workspace.library
        let url = workspace.folder.appendingPathComponent("Notes.pdf")
        try makePDF().write(to: url)
        let paper = try library.save(XCTUnwrap(Catalog.importFile(url, into: library.vault, kind: .lecture).first))
        let pages = try library.pageImages(paper.reference(page: 1), through: 2)
        let id = UUID()
        func lesson(_ attachment: ChatReading) throws -> PlanLesson {
            let turn = attachment.draft("Check this.", mode: .teach, chat: id, sketch: nil, previous: nil)
            let record = Record(id: id, title: "Pages", content: .conversation(Dialogue(turns: [turn])))
            let saved = try library.save(record, base: (try? library.get(id))?.revision)
            return try library.planLesson(turn, in: saved)
        }
        let edited = ChatReading(passage: pages.first, excerpt: "Only this edited text")
        let text = try lesson(edited)
        XCTAssertTrue(text.prompt.pages.isEmpty)
        XCTAssertEqual(text.prompt.passage, edited.excerpt)
        let images = ChatReading(passage: pages.first, companions: pages.rest)
        let first = try lesson(images)
        let restored = first.draft.chatReading
        XCTAssertEqual(restored, images)
        XCTAssertEqual(restored.range?.pages, 1...2)
        XCTAssertEqual(first.draft, restored.draft("Check this.", mode: .teach, chat: id, sketch: nil, previous: first.draft))
        XCTAssertNotEqual(first.draft.id, edited.draft("Check this.", mode: .teach, chat: id, sketch: nil, previous: first.draft).id)
        XCTAssertThrowsError(try lesson(ChatReading(passage: pages.first, companions: [paper.reference(page: 2)])))
        XCTAssertFalse(ChatReading(passage: pages.first, companions: Array(repeating: pages.first, count: 4)).supportsPlan)
        let model = PlanModel(slug: "test", display_name: "Model", visibility: "list")
        var prompt = first.prompt
        prompt.pages = [.init(number: 1, png: Data("Not an image".utf8))]
        XCTAssertThrowsError(try prompt.request(model: model, token: "test"))
        prompt.pages = Array(repeating: try XCTUnwrap(first.prompt.pages.first), count: 5)
        XCTAssertThrowsError(try prompt.request(model: model, token: "test"))
    }

    func testExplicitPageImagesStayInOrderAndKeepTheirSourceRevision() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace.folder) }
        let library = workspace.library
        let url = workspace.folder.appendingPathComponent("Slides.pdf")
        try makePDF().write(to: url)
        let record = try XCTUnwrap(Catalog.importFile(url, into: library.vault, kind: .lecture).first)
        let paper = try library.save(record)
        var renamed = record
        renamed.title = "Updated slides"
        _ = try library.save(renamed, base: paper.revision)
        let service = CommandService(library: library, instance: UUID())
        let state = try library.read()
        func request(_ input: [String]) throws -> ContextRequest {
            let values = ["ask", "new", "Which term?", "--source", paper.id.uuidString, "--revision", paper.revision] + input
            return try service.contextRequest(.init(values: values, cwd: workspace.folder.path),
                                              state: state, goal: nil)
        }
        let ordinary = try request(["--page", "2"])
        XCTAssertNil(ordinary.selection?.region)
        let selected = try request(["--page", "2", "--page-image", "--through", "4"])
        let refs = [try XCTUnwrap(selected.selection)] + selected.companions
        XCTAssertEqual(refs.compactMap(\.page), [2, 3, 4])
        for ref in refs {
            XCTAssertTrue(paper.contains(ref))
            let bytes = try library.vault.data(XCTUnwrap(ref.region?.snapshot))
            XCTAssertNotNil(NSImage(data: bytes))
        }
        var manifest = try selected.assemble(in: library, state: state)
        XCTAssertEqual(manifest.companions, selected.companions)
        // A text-only correction consumes a citation key but has no corresponding image.
        manifest.passages?.insert(.init(title: paper.title, label: "Passage correction",
                                        reference: paper.reference(page: 1), text: "Correction", priority: 5), at: 0)
        let question = Question(chat: UUID(), text: "Which term?", mode: .teach,
                                selection: selected.selection, companions: selected.companions, options: AgentOptions())
        let outbound = try Session(library: library).makeRequest(question, manifest: manifest, history: "")
        XCTAssertEqual(outbound.input.count, 2 * refs.count + 1)
        XCTAssertTrue(outbound.instructions.contains("Assigned reading: PDF pages 2–4"))
        XCTAssertTrue(outbound.instructions.contains("stop after PDF page 4"))
        XCTAssertTrue(outbound.instructions.contains("at most 3 topic headings"))
        XCTAssertTrue(outbound.instructions.contains("Keep all requested parts"))
        var compare = question
        compare.mode = .discuss
        compare.text = "Check each part of the solution against our earlier walkthrough."
        XCTAssertTrue(compare.guidance(goal: nil, offered: []).contains("Compare only the parts on PDF pages 2–4"))
        XCTAssertTrue(compare.guidance(goal: nil, offered: []).contains("each requested example"))
        compare.text = "Go through the examiner’s feedback and every error on these pages."
        let review = try Session(library: library).makeRequest(compare, manifest: manifest, history: "")
        XCTAssertTrue(review.instructions.contains("Review PDF pages 2–4"))
        XCTAssertTrue(review.instructions.contains("at most 3 headings"))
        XCTAssertTrue(review.instructions.contains("correct argument once"))
        XCTAssertTrue(review.instructions.contains("two display blocks per page"))
        XCTAssertTrue(review.instructions.contains("never infer missing marks"))
        XCTAssertTrue(review.instructions.contains("requested proofs"))
        XCTAssertFalse(review.instructions.contains("earlier answers"))
        compare.text = "Check the whole paper against our earlier solutions."
        XCTAssertFalse(compare.guidance(goal: nil, offered: []).contains("Review PDF pages"))
        XCTAssertFalse(compare.guidance(goal: nil, offered: []).contains("Compare only"))
        for prompt in ["Explain the coordinate change.", "Just a hint about the review annotations.",
                       "Review the examiner's feedback for the entire paper."] {
            compare.text = prompt
            XCTAssertFalse(compare.guidance(goal: nil, offered: []).contains("Review PDF pages"))
        }
        compare.text = "Read the review annotations and correct any mistakes."
        XCTAssertTrue(compare.guidance(goal: nil, offered: []).contains("Review PDF pages"))
        compare.selection?.region?.width = 0.25
        XCTAssertFalse(compare.guidance(goal: nil, offered: []).contains("Review PDF pages"))
        var single = question
        single.companions = []
        XCTAssertTrue(single.guidance(goal: nil, offered: []).contains("at most 1 topic heading"))
        single.selection?.region = nil
        XCTAssertTrue(single.guidance(goal: nil, offered: []).contains("Group a text reading"))
        single.text = "Only a hint, please."
        XCTAssertFalse(single.guidance(goal: nil, offered: []).contains("topic heading"))
        single.mode = .proof
        single.text = "Check the proof."
        XCTAssertFalse(single.guidance(goal: nil, offered: []).contains("topic heading"))
        let citations = manifest.index(library: library, state: state)
        for (i, ref) in refs.enumerated() {
            guard outbound.input.indices.contains(2 * i + 1),
                  case .text(let caption) = outbound.input[2 * i],
                  case .image(let image) = outbound.input[2 * i + 1] else {
                return XCTFail("The selected image and every companion need a preceding caption")
            }
            let key = "[[R\(i == 0 ? 1 : i + 2)]]"
            XCTAssertTrue(caption.contains(key), caption)
            XCTAssertTrue(caption.contains("Image \(i + 1) of 3"), caption)
            XCTAssertTrue(caption.contains("PDF page \(i + 2)"), caption)
            XCTAssertEqual(try citations.exact(key).revision, paper.revision)
            XCTAssertEqual(try citations.exact(key).page, ref.page)
            XCTAssertEqual(image.data, try library.vault.data(XCTUnwrap(ref.region?.snapshot)))
        }
        for flags in [["--page-image"], ["--page", "2", "--through", "3"],
                      ["--page-image", "--page", "2", "--through", "1"],
                      ["--page-image", "--page", "1", "--through", "5"],
                      ["--page-image", "--page", "2", "--through", "5"],
                      ["--page-image", "--page", "1", "--exclude", paper.id.uuidString]] {
            XCTAssertThrowsError(try request(flags), flags.joined(separator: " "))
        }
    }

    @MainActor func testStudyAnAssignmentOpensTheSameChatAndProtectsTheDraft() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace.folder) }
        let library = workspace.library
        let url = workspace.folder.appendingPathComponent("Lecture.pdf")
        try makePDF().write(to: url)
        let paper = try library.save(XCTUnwrap(Catalog.importFile(url, into: library.vault, kind: .lecture).first))
        let section = CourseReading(title: "Outline", start: paper.reference(page: 1), through: 3, stopBefore: "Exercises")
        let step = Milestone(title: "Group actions", source: paper.reference(page: 1), assignments: [section])
        let course = try library.save(Record(title: "Groups", content: .goal(Goal(kind: .course, path: [step]))))
        var chat = try CourseDiscussion(goal: course.id, step: step.id, in: library.read()).record
        let pages = try library.pageImages(section.start, through: 2)
        chat.content.conversation?.turns = [Turn(mode: .teach, question: "Teach me", answer: "Example", passage: pages.first,
                                                 companions: pages.rest, status: .finished, chatID: chat.id)]
        let saved = try library.save(chat)
        let desk = Desk()
        desk.library = library
        desk.state = try library.read()
        desk.visit(.item(course.id))
        desk.openCourseChat(course.id, step: step.id)
        XCTAssertEqual(desk.visibleReadings, pages.rest)
        try desk.prepareAssignment(section, goal: course.id, step: step.id)
        XCTAssertEqual(desk.activeChat, chat.id)
        XCTAssertEqual(desk.mode, .teach)
        XCTAssertEqual(desk.attachment?.page, 3)
        XCTAssertTrue(desk.readAlong.isEmpty)
        XCTAssertEqual(desk.referencePane?.ref.page, 3)
        XCTAssertTrue(desk.composer.contains("stop before the heading “Exercises”"))
        desk.composer = "Keep these edits"
        XCTAssertThrowsError(try desk.prepareAssignment(section, goal: course.id, step: step.id))
        XCTAssertEqual(desk.composer, "Keep these edits")
        desk.composer = ""
        desk.attachment = nil
        desk.excludedContext.insert(paper.id)
        XCTAssertThrowsError(try desk.prepareAssignment(section, goal: course.id, step: step.id))
        XCTAssertNil(desk.attachment)
        XCTAssertEqual(try library.get(chat.id).revision, saved.revision)
        XCTAssertEqual(try library.get(course.id).revision, course.revision)
    }

    @MainActor func testResumingACourseRetainsTheExactPagesAndOnlyAdvancesTheMatchingDraft() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace.folder) }
        let library = workspace.library
        let url = workspace.folder.appendingPathComponent("Lecture.pdf")
        try makePDF().write(to: url)
        let paper = try library.save(XCTUnwrap(Catalog.importFile(url, into: library.vault, kind: .lecture).first))
        let step = Milestone(title: "Group actions", source: paper.reference(page: 1))
        let goal = try library.save(Record(title: "Groups", content: .goal(Goal(kind: .course, path: [step]))))
        var record = try CourseDiscussion(goal: goal.id, step: step.id, in: library.read()).record
        let pages = try library.pageImages(paper.reference(page: 1), through: 2)
        let turn = Turn(mode: .teach, question: "Explain these.", answer: "Two examples.",
                        passage: pages.first, companions: pages.rest, status: .finished, chatID: record.id)
        record.content.conversation?.turns = [turn]
        let saved = try library.save(record)
        let desk = Desk()
        desk.library = library
        desk.state = try library.read()
        desk.visit(.item(goal.id))
        desk.openCourseChat(goal.id, step: step.id)
        XCTAssertEqual(desk.activeChat, saved.id)
        XCTAssertEqual(desk.attachment, pages.first)
        XCTAssertEqual(desk.visibleReadings, pages.rest)
        let next = try XCTUnwrap(desk.nextReading(after: turn))
        XCTAssertEqual(next.pages, 3...4)
        var draft = turn
        draft.answer = ""
        XCTAssertNil(draft.nextPages(in: desk.state))
        var edited = turn
        edited.submittedExcerpt = "Just this part"
        XCTAssertNil(edited.nextPages(in: desk.state))
        var stale = desk.state
        stale.waiting[paper.id] = ["pending"]
        XCTAssertNil(turn.nextPages(in: stale))
        desk.readAlong = [paper.reference(page: 4)]
        XCTAssertNil(desk.nextReading(after: turn))
        XCTAssertThrowsError(try desk.prepareReading(next))
        desk.readAlong = pages.rest
        desk.composer = "Wait for my attempt."
        XCTAssertNil(desk.nextReading(after: turn))
        XCTAssertThrowsError(try desk.prepareReading(next))
        XCTAssertEqual(desk.visibleReadings, pages.rest)
        desk.composer = ""
        desk.sketch = paper.ref
        XCTAssertNil(desk.nextReading(after: turn))
        desk.sketch = nil
        try desk.prepareReading(next, reveal: true)
        XCTAssertEqual(desk.attachment?.page, 3)
        XCTAssertEqual(desk.visibleReadings.compactMap(\.page), [4])
        XCTAssertEqual(desk.composer, next.question)
        XCTAssertEqual(desk.activeChat, saved.id)
        XCTAssertEqual(try library.get(saved.id), saved)
    }

    @MainActor func testStudyNextPagesStagesOnlyADraftAndKeepsRangesOnFailure() throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace.folder) }
        let library = workspace.library
        let url = workspace.folder.appendingPathComponent("Pages.pdf")
        try makePDF().write(to: url)
        let source = try library.save(XCTUnwrap(Catalog.importFile(url, into: library.vault, kind: .lecture).first))
        let desk = Desk()
        desk.library = library
        desk.state = try library.read()
        let initial = try XCTUnwrap(ReadingRange(source.reference(page: 1), through: 3))
        try desk.prepareReading(initial)
        XCTAssertEqual(desk.composer, initial.question)
        XCTAssertEqual(desk.mode, .teach)
        XCTAssertEqual(desk.attachment?.page, 1)
        XCTAssertEqual(desk.visibleReadings.compactMap(\.page), [2, 3])
        XCTAssertTrue(try library.read().records(.conversation).isEmpty)
        let request = Question(chat: UUID(), text: desk.composer, mode: .teach, selection: desk.attachment,
                               companions: desk.visibleReadings, options: AgentOptions())
        let turn = Turn(mode: .teach, question: desk.composer, answer: "The comparison.",
                        passage: desk.attachment, companions: desk.visibleReadings, status: .finished)
        XCTAssertNil(desk.nextReading(after: turn))
        desk.attachment = nil
        desk.composer = ""
        let next = try XCTUnwrap(desk.nextReading(after: turn))
        XCTAssertEqual(next.pages, 4...4)
        XCTAssertNil(next.next(in: source))
        desk.activeChat = request.chat
        desk.restoreFailedQuestion(request, prepared: nil)
        XCTAssertEqual(desk.attachment, request.selection)
        XCTAssertEqual(desk.visibleReadings, request.companions)
        desk.attachment = nil
        desk.composer = "Work through the last diagram."
        desk.restoreFailedQuestion(request, prepared: nil)
        XCTAssertNil(desk.attachment)
        try desk.prepareReading(next)
        XCTAssertEqual(desk.composer, "Work through the last diagram.")
        XCTAssertEqual(desk.attachment?.page, 4)
        desk.attachment = nil
        desk.excludedContext.insert(source.id)
        XCTAssertThrowsError(try desk.prepareReading(initial))
        desk.excludedContext = []
        var newer = source.record
        newer.title = "Revised"
        _ = try library.save(newer, base: source.revision)
        XCTAssertThrowsError(try desk.prepareReading(initial))
    }

    func testReadingRangeRequiresConsecutiveFullPagesInOneEdition() throws {
        let id = UUID()
        let original = SelectionRegion(x: 0, y: 0, width: 1, height: 1, snapshot: "image")
        func page(_ number: Int, _ version: String = "v") -> Reference {
            Reference(record: id, revision: version, page: number, region: original)
        }
        XCTAssertEqual(ReadingRange(images: [page(3), page(4)])?.pages, 3...4)
        XCTAssertNil(ReadingRange(images: [page(3), page(5)]))
        XCTAssertNil(ReadingRange(images: [page(3), page(4, "new")]))
        XCTAssertNil(ReadingRange(images: (1...5).map { page($0) }))
        var crop = page(3)
        crop.region?.height = 0.5
        XCTAssertNil(ReadingRange(images: [crop]))
        let unit = SourceUnit(title: "End of section", first: 2, last: 3)
        let pdf = Source(filename: "book.pdf", original: "abc", pages: 6, units: [unit])
        let item = Saved(record: Record(id: id, title: "Book", content: .source(pdf)),
                         revision: "v", date: .now, author: "Reader")
        let start = item.reference(page: 2, unit: unit.id)
        XCTAssertEqual(ReadingRange.choices(from: start, in: item).map(\.pages), [2...2, 2...3])
        XCTAssertEqual(ReadingRange.choices(from: item.reference(page: 1), in: item).last?.pages, 1...4)
        XCTAssertEqual(ReadingRange.choices(from: item.reference(page: 6), in: item).map(\.pages), [6...6])
        XCTAssertTrue(ReadingRange.choices(from: item.reference(page: 2, quote: "Only this"), in: item).isEmpty)
        XCTAssertTrue(ReadingRange.choices(from: crop, in: item).isEmpty)
        var superseded = start
        superseded.revision = "old"
        XCTAssertTrue(ReadingRange.choices(from: superseded, in: item).isEmpty)
        let last = item.reference(page: 3, unit: unit.id, region: original)
        XCTAssertNil(try XCTUnwrap(ReadingRange(images: [last])).next(in: item))
    }

    func testPDFKitImageMarkersAreNotAReadableTextLayer() {
        XCTAssertNil("\u{fffc}\n\u{fffc} \n".pdfReadingText)
        XCTAssertNil(" \n\t".pdfReadingText)
        XCTAssertEqual("∈".pdfReadingText, "∈")
        let mixed = "\u{fffc} Lemma 2. 𝑓 is bounded."
        XCTAssertEqual(mixed.pdfReadingText, "  Lemma 2. 𝑓 is bounded.")
        XCTAssertEqual(mixed.utf16.count, mixed.pdfReadingText?.utf16.count)
    }

    @MainActor
    func testImageSlidesUseRecognitionAndKeepTheOriginalForComparison() async throws {
        let workspace = try makeWorkspace()
        defer { try? FileManager.default.removeItem(at: workspace.folder) }
        let document = PDFDocument()
        for label in ["Calculus lecture", "Already checked"] {
            let image = NSImage(size: NSSize(width: 720, height: 320), flipped: false) { rect in
                NSColor.white.setFill()
                rect.fill()
                (label as NSString).draw(at: CGPoint(x: 40, y: 140),
                                         withAttributes: [.font: NSFont.systemFont(ofSize: 46),
                                                          .foregroundColor: NSColor.black])
                return true
            }
            document.insert(try XCTUnwrap(PDFPage(image: image)), at: document.pageCount)
        }
        let url = workspace.folder.appendingPathComponent("Scan.pdf")
        let bytes = try XCTUnwrap(document.dataRepresentation())
        try bytes.write(to: url)
        let library = workspace.library
        var record = try XCTUnwrap(Catalog.importFile(url, into: library.vault, kind: .lecture).first)
        var source = try XCTUnwrap(record.content.source)
        let text = "Lemma 1. Every bounded monotone sequence converges."
        try source.transcribe(page: 2, recognized: nil, text: text)
        record.content = .source(source)
        let before = try library.save(record)
        let reader = try SourceReader(library: library, source: source)
        XCTAssertThrowsError(try reader.text(page: 1))
        let ref = before.reference(page: 2, quote: text)
        let preview = try ReferencePreview.load(ref, in: library)
        XCTAssertTrue(preview.source.contains("Manual transcription"))
        XCTAssertTrue(preview.text.contains(text))
        XCTAssertNil(preview.image)
        let scanned = try await PageText(item: before, page: 1).fillingMissing(in: library, through: 2)
        let result = try XCTUnwrap(scanned.content.source)
        XCTAssertTrue(result.transcription(1)?.text.localizedCaseInsensitiveContains("Calculus") == true)
        XCTAssertEqual(result.transcription(2)?.text, text)
        XCTAssertEqual(try library.vault.data(XCTUnwrap(result.original)), bytes)
    }

    func testRotatedRegionMatchesTheReadersTopLeft() throws {
        let data = NSMutableData()
        var media = CGRect(x: 0, y: 0, width: 240, height: 140)
        let writer = try XCTUnwrap(CGDataConsumer(data: data))
        let context = try XCTUnwrap(CGContext(consumer: writer, mediaBox: &media, nil))
        context.beginPDFPage(nil)
        let line = CGRect(x: 25, y: 60, width: 80, height: 20)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 25, y: 60, width: 40, height: 20))
        context.endPDFPage()
        context.closePDF()
        let file = try XCTUnwrap(PDFDocument(data: data as Data))
        let page = try XCTUnwrap(file.page(at: 0))
        page.setBounds(CGRect(x: 5, y: 10, width: 200, height: 120), for: .cropBox)
        for (turn, left, top) in [(0, 20, 50), (90, 50, 20), (180, 100, 50), (270, 50, 100)] {
            page.rotation = turn
            let width = turn % 180 == 0 ? 80 : 20
            let rect = page.pageRect(fromTopLeft: CGRect(x: left, y: top, width: width, height: 100 - width))
            XCTAssertEqual(rect, line)
            let region = try XCTUnwrap(SelectionRegion.capture(page: page, crop: rect))
            let image = try XCTUnwrap(NSBitmapImageRep(data: region.png(from: page)))
            XCTAssertEqual(image.pixelsWide, width * 3)
            XCTAssertEqual(image.pixelsHigh, (100 - width) * 3)
            let first = try XCTUnwrap(image.colorAt(x: 15, y: 15)?.usingColorSpace(.deviceRGB))
            let last = try XCTUnwrap(image.colorAt(x: image.pixelsWide - 15, y: image.pixelsHigh - 15)?.usingColorSpace(.deviceRGB))
            XCTAssertEqual(first.redComponent < 0.1, turn < 180)
            XCTAssertEqual(last.redComponent < 0.1, turn >= 180)
        }
    }

    private func makePDF() -> Data {
        let page = "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Contents 12 0 R /Resources << >> >>"
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R /Outlines 7 0 R >>",
            "<< /Type /Pages /Count 4 /Kids [3 0 R 4 0 R 5 0 R 6 0 R] >>",
            page, page, page, page,
            "<< /Type /Outlines /First 8 0 R /Last 10 0 R /Count 3 >>",
            "<< /Title (Groups) /Parent 7 0 R /Next 10 0 R /First 9 0 R /Last 9 0 R /Count 1 /Dest [3 0 R /Fit] >>",
            "<< /Title (Examples) /Parent 8 0 R /Dest [4 0 R /Fit] >>",
            "<< /Title (Quotients) /Parent 7 0 R /Prev 8 0 R /Dest [5 0 R /Fit] >>",
            "<< /Title (Group theory lecture notes) /Author (Ada Example) /Subject (DOI: 10.1234/groups) >>",
            "<< /Length 4 >>\nstream\nq\nQ\nendstream",
        ]
        var pdf = "%PDF-1.4\n".utf8Data
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(pdf.count)
            pdf.append("\(index + 1) 0 obj\n\(object)\nendobj\n".utf8Data)
        }
        let xref = pdf.count
        let count = objects.count + 1
        pdf.append("xref\n0 \(count)\n0000000000 65535 f \n".utf8Data)
        for offset in offsets {
            pdf.append(String(format: "%010d 00000 n \n", offset).utf8Data)
        }
        pdf.append("trailer\n<< /Size \(count) /Root 1 0 R /Info 11 0 R >>\nstartxref\n\(xref)\n%%EOF\n".utf8Data)
        return pdf
    }
}
