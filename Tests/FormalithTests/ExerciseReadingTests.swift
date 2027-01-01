import AppKit
import CoreText
import PDFKit
import XCTest
@testable import Formalith

final class ExerciseReadingTests: XCTestCase {
    private func sheet(_ pages: [[(String, CGFloat)]]) throws -> Data {
        let bytes = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 320, height: 420)
        let context = try XCTUnwrap(CGContext(consumer: try XCTUnwrap(CGDataConsumer(data: bytes)), mediaBox: &box, nil))
        let font = CTFontCreateWithName("Helvetica" as CFString, 13, nil)
        for lines in pages {
            context.beginPDFPage(nil)
            for (text, height) in lines {
                let string = NSAttributedString(string: text, attributes: [.font: font])
                context.textPosition = CGPoint(x: 42, y: height)
                CTLineDraw(CTLineCreateWithAttributedString(string), context)
            }
            context.endPDFPage()
        }
        context.closePDF()
        return bytes as Data
    }

    func testPromptShowsTheOriginalProblemAndStopsBeforeTheKey() throws {
        let bytes = try sheet([[("Problem 1", 360), ("Earlier text.", 335), ("Problem 2", 270), ("Find the area.", 244),
                               ("Solution: ten.", 155), ("Problem 3", 75), ("Next exercise.", 48)]])
        let pdf = try XCTUnwrap(PDFDocument(data: bytes))
        let page = try XCTUnwrap(pdf.page(at: 0))
        let units = (1...3).map { SourceUnit(title: "Problem \($0)", first: 1, last: 1) }
        let crop = try XCTUnwrap(ExerciseReading.region(page, number: 1, unit: units[1], units: units))
        let box = crop.rect(in: page)
        XCTAssertTrue(box.contains(CGPoint(x: 50, y: 270)))
        XCTAssertTrue(box.contains(CGPoint(x: 50, y: 244)))
        XCTAssertLessThan(box.maxY, 320)
        XCTAssertGreaterThan(box.minY, 175)
        XCTAssertLessThan(box.height, 90)
        XCTAssertNil(ExerciseReading.region(page, number: 1, unit: SourceUnit(title: "Problem 9", first: 1, last: 1), units: units))
        let next = try XCTUnwrap(ExerciseReading.region(page, number: 1, unit: units[2], units: units))
        XCTAssertLessThan(next.rect(in: page).maxY, 134)
    }

    func testPrintedSolutionsAndUncertainStartsStayClosed() throws {
        let unit = SourceUnit(title: "Question 2", first: 1, last: 1)
        for lines: [(String, CGFloat)] in [
            [("Question 1", 310), ("Question 20", 200)],
            [("Question 2", 360), ("Get x.", 310), ("Question 2", 240), ("Other x.", 220)],
            [("Question 2", 300), ("Find the volume.", 260), ("The answer follows without a heading.", 150)]
        ] {
            let document = try XCTUnwrap(PDFDocument(data: sheet([lines])))
            let page = try XCTUnwrap(document.page(at: 0))
            XCTAssertNil(ExerciseReading.region(page, number: 1, unit: unit, units: [unit], printedKey: true))
            if lines.count != 3 { XCTAssertNil(ExerciseReading.region(page, number: 1, unit: unit, units: [unit])) }
        }
    }

    func testInstructionOnTheNextLineSurvivesButWritingSpaceAndFooterDoNot() throws {
        let bytes = try sheet([[("QUESTION 1.", 340), ("Write your", 315), ("answer in terms of t.", 293),
                                ("Problem 1 continues on the next page", 45), ("1", 16)]])
        let document = try XCTUnwrap(PDFDocument(data: bytes))
        let page = try XCTUnwrap(document.page(at: 0))
        let unit = SourceUnit(title: "Problem 1", first: 1, last: 1)
        let area = try XCTUnwrap(ExerciseReading.region(page, number: 1, unit: unit, units: [unit]))
        let box = area.rect(in: page)
        XCTAssertTrue(box.contains(CGPoint(x: 55, y: 293)))
        XCTAssertGreaterThan(box.minY, 278)
    }

    func testBlankContinuationIsOmittedOnlyWithEmptyInterior() throws {
        let bytes = try sheet([[("AB1234", 390), ("Matriculation Number 1 See next page.", 21)],
                               [("AB1234", 390), ("(b) Differentiate the curve.", 289), ("2 See next page.", 21)]])
        let document = try XCTUnwrap(PDFDocument(data: bytes))
        XCTAssertTrue(ExerciseReading.writingSpace(try XCTUnwrap(document.page(at: 0))))
        XCTAssertFalse(ExerciseReading.writingSpace(try XCTUnwrap(document.page(at: 1))))
    }

    func testMultiplePagesKeepRevisionAndUnitWithNoWritesDuringPreview() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = try Library(folder, create: true)
        let bytes = try sheet([[("QUESTION 1.", 360), ("Compute the integral.", 335), ("Compute both bounds.", 311), ("Question 1 continues on the next page.", 50)],
                               [("Show your reasoning.", 360), ("QUESTION 2.", 280), ("The next one.", 252)]])
        let digest = try library.vault.put(bytes)
        let units = [SourceUnit(title: "Problem 1", first: 1, last: 2), SourceUnit(title: "Problem 2", first: 2, last: 2)]
        let source = Source(filename: "questions.pdf", original: digest, pages: 2, units: units)
        let paper = try library.save(Record(title: "Worksheet", content: .source(source)))
        let ref = paper.reference(page: 1, unit: units[0].id)
        var updated = paper.record
        updated.title = "Newer title"
        _ = try library.save(updated, base: paper.revision)
        let pages = try library.exerciseReadings(for: ref)
        XCTAssertEqual(pages.map(\.reference.page), [1, 2])
        for page in pages {
            XCTAssertEqual(page.reference.revision, paper.revision)
            XCTAssertEqual(page.reference.unit, ref.unit)
            XCTAssertEqual(page.reference.sourceDigest, digest)
            XCTAssertNil(page.reference.region?.snapshot)
            XCTAssertNotNil(NSImage(data: page.png))
        }
        let end = try XCTUnwrap(PDFDocument(data: bytes)?.page(at: 1))
        XCTAssertGreaterThan(try XCTUnwrap(pages.last?.reference.region).rect(in: end).minY, 300)
        let quote = paper.reference(page: 1, quote: "Compute the integral.")
        let excerpt = try XCTUnwrap(library.exerciseReadings(for: quote).first)
        XCTAssertEqual(excerpt.reference.quote, quote.quote)
        XCTAssertNotNil(excerpt.reference.region)
        XCTAssertTrue(try library.exerciseReadings(for: paper.reference(page: 1, quote: "Compute")).isEmpty)
        XCTAssertTrue(try library.exerciseReadings(for: paper.reference(page: 1)).isEmpty)
        XCTAssertTrue(try library.exerciseReadings(for: paper.reference(page: 2, unit: units[0].id)).isEmpty)
        XCTAssertEqual(try library.vault.data(digest), bytes)
    }
}
