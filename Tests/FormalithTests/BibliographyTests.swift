import Foundation
import XCTest
@testable import Formalith

final class BibliographyTests: XCTestCase {
    func testBiblatexPreambleAndReferencesFollowAnExactUnicodeSelection() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = try Library(folder, create: true)
        let paper = try library.save(Record(title: "An argument", content: .source(Source(authors: "A. Author"))))
        var project = Project.starter(.manuscript)
        let raw = #"\usepackage{biblatex}\begin{document}𝑉 in [here].\end{document}"#
        project.files[project.root] = .text(raw)
        let bad = (raw as NSString).range(of: "𝑉").location + 1
        XCTAssertThrowsError(try project.insertCitation(paper, in: project.root, range: NSRange(location: bad, length: 0)))
        XCTAssertEqual(project.files[project.root]?.text, raw)
        let saved = try project.insertCitation(paper, in: project.root, range: (raw as NSString).range(of: "[here]"))
        let tex = try XCTUnwrap(project.files[project.root]?.text)
        XCTAssertTrue(tex.contains(#"\addbibresource{references.bib}"#))
        XCTAssertTrue(tex.contains(#"\printbibliography"#))
        XCTAssertTrue((tex as NSString).substring(to: saved.cursor).hasSuffix("𝑉 in \\cite{\(saved.key)}"))
        XCTAssertEqual(try project.cite(paper), saved.key)
        XCTAssertEqual(project.citations.count, 1)
    }

    func testMetadataRefreshKeepsTheCitedVersionAndHoldsNewEditionsAndManualEdits() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = try Library(folder, create: true)
        var source = Source(original: try library.vault.put(Data("edition A".utf8)), authors: "A. Author")
        let paper = try library.save(Record(title: "An argument", content: .source(source)))
        var project = Project.starter(.manuscript)
        let key = try project.cite(paper)
        let thesis = try library.save(Record(title: "Thesis", content: .project(project)))
        let before = project.files["references.bib"]
        func publish(_ item: Saved) throws -> Saved {
            var record = item.record
            record.content = .source(source)
            return try library.save(record, base: item.revision)
        }
        source.year = "2024"
        let corrected = try publish(paper)
        let refreshed = try library.reconcile()
        XCTAssertEqual(refreshed.refreshedKeys, [key])
        let changed = try XCTUnwrap(refreshed.current[thesis.id])
        guard case .project(var cited) = changed.record.content else { return XCTFail() }
        XCTAssertEqual(cited.citations.first?.source, paper.ref)
        XCTAssertEqual(cited.citations.first?.current, corrected.ref)
        XCTAssertTrue(cited.files["references.bib"]?.text?.contains("2024") == true)
        XCTAssertEqual(try library.dereference(thesis.ref).record.content.project?.files["references.bib"], before)
        XCTAssertTrue(try library.reconcile().refreshedKeys.isEmpty)
        source.original = try library.vault.put(Data("edition B".utf8))
        source.edition = "2"
        let next = try publish(corrected)
        let review = try XCTUnwrap(library.reconcile().citationReviews.first)
        XCTAssertEqual(try library.get(thesis.id).revision, changed.revision)
        let approved = try library.decideCitation(review, update: true)
        XCTAssertThrowsError(try library.decideCitation(review, update: false))
        var record = approved.record
        cited = try XCTUnwrap(record.content.project)
        let entry = try XCTUnwrap(cited.files["references.bib"]?.text)
        cited.files["references.bib"] = .text(entry.replacingOccurrences(of: "2024", with: "2023"))
        record.content = .project(cited)
        let custom = try library.save(record, base: approved.revision)
        source.year = "2025"
        _ = try publish(next)
        let held = try XCTUnwrap(library.reconcile().citationReviews.first)
        XCTAssertNil(held.file)
        XCTAssertThrowsError(try library.decideCitation(held, update: true))
        XCTAssertEqual(try library.get(thesis.id).revision, custom.revision)
        _ = try library.decideCitation(held, update: false)
        XCTAssertTrue(try library.reconcile().citationReviews.isEmpty)
    }
}
