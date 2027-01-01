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

    @MainActor func testHintCarriesTheProblemImageButNoPriorSolutionOrOtherWork() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = try Library(folder, create: true)
        let bytes = try sheet([[("Problem 1", 360), ("Find the area.", 318), ("Solution: ten.", 210)]])
        let unit = SourceUnit(title: "Problem 1", first: 1, last: 1)
        let source = Source(filename: "worksheet.pdf", original: try library.vault.put(bytes), pages: 1, units: [unit])
        let paper = try library.save(Record(title: "Worksheet", content: .source(source)))
        let ref = paper.reference(page: 1, unit: unit.id)
        let goal = try library.save(Record(title: "Area", content: .goal(Goal(progress: "Prior worked answer"))))
        var exercise = Exercise(prompt: "Show your reasoning.", solution: "Answer key", source: ref)
        exercise.working.work = "My first approach"
        let first = try exercise.submit()
        exercise.attempts[0].feedback = "Hidden feedback"
        exercise.working.work = "My later solution"
        _ = try exercise.submit()
        let item = try library.save(Record(title: "Q1", content: .exercise(exercise), goals: [goal.id]))
        let prior = Turn(mode: .teach, question: "All steps", answer: "Full solution", passage: ref, status: .finished)
        let earlier = Turn(mode: .hint, question: "How to start?", answer: "Choose a base", passage: item.ref, status: .finished)
        let chat = try library.save(Record(title: "Tutor", content: .conversation(Dialogue(turns: [prior, earlier])), goals: [goal.id]))
        _ = try library.save(Record(title: "Study", content: .note(Note(blocks: [Block(text: "From the key")])), goals: [goal.id]))
        let desk = Desk()
        desk.library = library
        desk.state = try library.read()
        desk.visit(.item(chat.id))
        desk.visit(.item(item.id))
        desk.access = .full
        let implicit = try desk.readingsForMessage(item.ref)
        XCTAssertEqual(implicit.count, 1)
        desk.access = .scoped
        XCTAssertEqual(try desk.readingsForMessage(nil), [])
        try desk.preparePractice(item.id)
        XCTAssertEqual(desk.readAlong, implicit)
        let manifest = try desk.nextContext.assemble(in: library, state: desk.state)
        var index = manifest.index(library: library, state: desk.state)
        let history = manifest.discussion(chat, index: &index, question: desk.composer)
        let q = Question(chat: chat.id, goal: goal.id, text: desk.composer, mode: desk.mode, selection: desk.attachment,
                         companions: desk.visibleReadings, options: AgentOptions())
        let request = try Session(library: library).makeRequest(q, manifest: manifest, history: history)
        XCTAssertTrue(request.tools.isEmpty)
        XCTAssertEqual(request.input.count, 3)
        guard case .image(let image) = request.input[1], case .text(let text) = request.input[2] else { return XCTFail() }
        XCTAssertTrue(text.contains(exercise.prompt))
        XCTAssertTrue(text.contains("Choose a base"))
        for hidden in ["Answer key", "Prior worked answer", "From the key", "Full solution", "My later solution", first.work] {
            XCTAssertFalse(text.contains(hidden), hidden)
        }
        XCTAssertEqual(image.data, try library.exerciseReadings(for: ref).first?.png)
        XCTAssertEqual(try index.exact("[[R2]]").revision, paper.revision)
        desk.readAlong = []
        XCTAssertEqual(try desk.readingsForMessage(desk.attachment), [])
        desk.attachment = nil
        desk.composer = ""
        try desk.preparePractice(item.id, attempt: first.id)
        XCTAssertEqual(desk.mode, .proof)
        XCTAssertEqual(desk.attachment?.block, first.id)
        let check = try desk.nextContext.assemble(in: library, state: desk.state)
        XCTAssertTrue(check.text.contains(first.work))
        XCTAssertFalse(check.text.contains("My later solution"))
        XCTAssertFalse(check.text.contains("Hidden feedback"))
        XCTAssertEqual(try library.get(item.id), item)
    }

    func testPlanHintKeepsOnlyHintsFromThisExerciseAndEdition() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = try Library(folder, create: true)
        let bytes = try sheet([[("Problem 1", 360), ("Find the area.", 318), ("Solution: ten.", 210)]])
        let unit = SourceUnit(title: "Problem 1", first: 1, last: 1)
        let source = Source(filename: "worksheet.pdf", original: try library.vault.put(bytes), pages: 1, units: [unit])
        let paper = try library.save(Record(title: "Worksheet", content: .source(source)))
        let ref = paper.reference(page: 1, unit: unit.id)
        let step = Milestone(title: "Tutorial 1", source: ref)
        let course = try library.save(Record(title: "Geometry", content: .goal(Goal(kind: .course, path: [step]))))
        var exercise = Exercise(prompt: "Find the area.", hints: ["A built-in hint"], solution: "Secret answer", source: ref)
        exercise.working.work = "My first approach"
        let first = try exercise.submit()
        exercise.attempts[0].feedback = "Feedback from an earlier review"
        exercise.working.work = "Another attempt"
        _ = try exercise.submit()
        let item = try library.save(Record(title: "Question 1", content: .exercise(exercise), goals: [course.id]))
        let plan = try XCTUnwrap(CourseDiscussion.practice(item, goal: course.id, in: library.read()))
        let chat = plan.record.id
        func answer(_ mode: TutorMode, _ selection: Reference, _ text: String) -> Turn {
            Turn(mode: mode, question: "Help", answer: text, passage: selection, status: .finished, chatID: chat)
        }
        var previous = item.ref
        previous.revision = String(repeating: "0", count: 64)
        let answers = [answer(.teach, item.ref, "Complete solution"), answer(.hint, paper.ref, "Different exercise"),
                       answer(.hint, previous, "Previous edition"), answer(.hint, item.ref, "Choose a base"),
                       answer(.hint, item.reference(block: first.id), "What is perpendicular?")]
        var base: String?
        for attempt in [nil, first.id] as [UUID?] {
            let question = try library.practiceQuestion(item, attempt: attempt)
            let material = question.reading
            let excerpt = try XCTUnwrap(material.excerpt)
            XCTAssertTrue(excerpt.contains(exercise.prompt))
            XCTAssertEqual(excerpt.contains(first.work), attempt != nil)
            for hidden in [first.id.uuidString, "Another attempt", "Feedback from an earlier review", "Secret answer", "A built-in hint"] {
                XCTAssertFalse(excerpt.contains(hidden), hidden)
            }
            XCTAssertTrue(material.supportsPlan)
            let draft = material.draft(question.prompt, mode: question.mode, chat: chat, sketch: nil, previous: nil)
            var record = plan.record
            record.content.conversation?.turns = answers + [draft]
            let saved = try library.save(record, base: base)
            base = saved.revision
            let lesson = try library.planLesson(draft, in: saved)
            XCTAssertEqual(lesson.prompt.history.map(\.answer), [attempt == nil ? "Choose a base" : "What is perpendicular?"])
            XCTAssertEqual(lesson.prompt.pages.map(\.png), try library.exerciseReadings(for: ref).map(\.png))
            XCTAssertEqual(lesson.draft.passage?.block, attempt)
            XCTAssertTrue(lesson.draft.isSavedQuestion)
            XCTAssertEqual(try library.get(item.id).revision, item.revision)
        }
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
