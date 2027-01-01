import Foundation
import Providers
import XCTest
@testable import Formalith

final class GuidanceTests: XCTestCase {
    func testExercisesBelongToAnExactReadingAndGoalWithoutChangingProgress() throws {
        let goal = UUID()
        let unit = UUID()
        let second = UUID()
        var book = Source(pages: 6)
        book.units = [SourceUnit(id: unit, title: "First", first: 4, last: 4),
                      SourceUnit(id: second, title: "Second", first: 4, last: 4)]
        let paper = Saved(record: Record(title: "Notes", content: .source(book)),
                          revision: "v1", date: .now, author: "Test")
        var state = LibraryState()
        state.current[paper.id] = paper
        let here = paper.reference(page: 4)
        let step = paper.reference(page: 4, unit: unit)
        func put(_ title: String, _ source: Reference, _ goals: [UUID]) -> Saved {
            let record = Record(title: title, content: .exercise(Exercise(prompt: "Why?", source: source)), goals: goals)
            let saved = Saved(record: record, revision: "v", date: .now, author: "Test")
            state.current[saved.id] = saved
            return saved
        }
        let exercise = put("A", here, [goal])
        _ = put("B", paper.reference(page: 5), [goal])
        _ = put("Other course", here, [UUID()])
        _ = put("Other section", paper.reference(page: 4, unit: second), [goal])
        _ = put("Missing section", paper.reference(page: 4, unit: UUID()), [goal])
        XCTAssertTrue(here.sharesReadingPage(with: step))
        XCTAssertTrue(step.sharesReadingPage(with: here))
        XCTAssertFalse(step.sharesReadingPage(with: paper.reference(page: 4, unit: second)))
        _ = put("Other edition", Reference(record: paper.id, revision: "v0", page: 4), [goal])
        let note = put("Hidden", here, [goal])
        state.current[note.id]?.record.archived = true
        let planned = ReadingExercises(state, goal: goal)
        XCTAssertEqual(planned.at(step), [exercise])
        XCTAssertEqual(ReadingExercises(state).at(here).count, 3)
        XCTAssertTrue(planned.at(paper.ref).isEmpty)
        XCTAssertNil(state.current[exercise.id]?.record.content.exercise?.draft)
        state.conflicts[exercise.id] = [exercise]
        XCTAssertTrue(ReadingExercises(state, goal: goal).at(step).isEmpty)
        state.conflicts = [:]
        state.waiting[paper.id] = ["v2"]
        XCTAssertTrue(ReadingExercises(state).at(here).isEmpty)
    }

    func testPracticeOnlyTypesetsHelpTheLearnerHasRevealed() throws {
        let one = "Find the two conditional means."
        let two = "Average their squared differences from the mean."
        let answer = #"The variance is $\frac{5}{4}$."#
        var exercise = Exercise(prompt: "Which term changed?", hints: [one, two], solution: answer)
        exercise.working.work = "I think both terms changed."
        XCTAssertEqual(exercise.reading(showSolution: true).map(\.text), [exercise.prompt])
        exercise.working.showHint(one)
        let visible = exercise.reading(showSolution: true, includeWork: true)
        XCTAssertEqual(visible.map(\.text), [exercise.prompt, exercise.working.work, one])
        XCTAssertEqual(visible.compactMap(\.heading), ["Draft", "Hint 1"])
        exercise.working.showSolution()
        XCTAssertEqual(exercise.reading(showSolution: true).map(\.text), [exercise.prompt, one, answer])
        XCTAssertEqual(exercise.reading(showSolution: false).map(\.text), [exercise.prompt, one])
        XCTAssertEqual(exercise.working.minimum, .solution)
        _ = try exercise.submit()
        XCTAssertEqual(exercise.reading(showSolution: true).map(\.text), [exercise.prompt])
        XCTAssertEqual(exercise.attempts.first?.support, .solution)
    }

    func testInsertionExcerptsRespectTheSelectedSectionAndUnicodeBoundaries() throws {
        let left = String(repeating: "𝕊ℚ", count: 820)
        let right = String(repeating: "∑", count: 555)
        let selected = Block(text: left + right)
        let record = Record(title: "Operators", content: .note(Note(blocks: [Block(text: "Other"), selected])))
        let saved = Saved(record: record, revision: "base", date: Date(), author: "You")
        func request(_ offset: Int) throws -> InsertionRequest {
            try InsertionRequest(item: saved, file: nil, block: selected.id, offset: offset)
        }
        let result = try request(left.utf16.count)
        XCTAssertTrue(left.hasSuffix(result.before))
        XCTAssertTrue(right.hasPrefix(result.after))
        XCTAssertLessThanOrEqual(result.before.utf8.count + result.after.utf8.count, 5750)
        XCTAssertEqual(result.target.block, selected.id)
        XCTAssertThrowsError(try request(1))
        XCTAssertThrowsError(try request(.max))
    }

    func testHintsStayInOrderThroughSavingAndContinuing() throws {
        var exercise = Exercise(prompt: "Prove it", hints: ["", "Try a line", "Try a line", "Then a flag"])
        XCTAssertEqual(exercise.nextHint, "Try a line")
        exercise.working.showHint(try XCTUnwrap(exercise.nextHint))
        exercise.working.work = "Count each nonzero vector."
        let attempt = try exercise.submit()
        XCTAssertEqual(attempt.support, .guided)
        XCTAssertEqual(attempt.hints, ["Try a line"])
        XCTAssertEqual(exercise.nextHint, "Try a line")
        try exercise.resume(attempt)
        XCTAssertEqual(exercise.nextHint, "Then a flag")
        exercise.working.showHint(try XCTUnwrap(exercise.nextHint))
        XCTAssertNil(exercise.nextHint)
        XCTAssertFalse(exercise.working.available.contains(.independent))
    }

    func testExerciseCarriesWorkAndKeepsUnopenedMaterialOutOfContext() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = try Library(dir, create: true)
        var question = Exercise(prompt: "Find the missing hypothesis", hints: ["Conjugate", "Try inverses"], solution: "Hidden answer")
        question.working.work = "The element commutes."
        question.working.support = .independent
        question.working.showHint("Conjugate")
        XCTAssertFalse(question.working.available.contains(.independent))
        let draft = try library.save(Record(title: "What fails?", content: .exercise(question)))
        question = try XCTUnwrap(Library(dir, create: false).get(draft.id).record.content.exercise)
        let first = try question.submit()
        XCTAssertEqual(first.support, .guided)
        try question.resume(first)
        XCTAssertEqual(question.working.work, first.work)
        question.working.showSolution()
        question.working.work = "Later answer"
        XCTAssertEqual(try question.submit().support, .solution)
        var record = draft.record
        record.content = .exercise(question)
        let saved = try library.save(record, base: draft.revision)
        let request = ContextRequest(selection: saved.reference(block: first.id))
        let context = try request.assemble(in: library, state: library.read())
        XCTAssertTrue(context.text.contains(first.work))
        for hidden in ["Later answer", "Hidden answer", "Try inverses"] {
            XCTAssertFalse(context.text.contains(hidden))
        }
        XCTAssertThrowsError(try ContextRequest(selection: draft.reference(block: first.id))
            .assemble(in: library, state: library.read()))
    }

    func testNumberedReadingRanksAboveGenericLectureMatches() {
        let question = ContextAttention(question: "What did we use in lecture 7?", reading: nil)
        func match(_ title: String) -> ContextAttention.Match {
            question.match(Saved(record: Record(title: title, content: .source(Source())), revision: "r", date: .now, author: "Test"), in: nil)
        }
        XCTAssertTrue(match("Lecture 07 • Angles").strong)
        XCTAssertFalse(match("Lecture 17 • Angles").matched)
        XCTAssertFalse(match("Tutorial 7").matched)
    }

    func testFocusedQuestionKeepsNeighboringAttemptsOutOfTheLesson() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = try Library(dir, create: true)
        let goal = try lib.save(Record(title: "Vectors", content: .goal(Goal(kind: .course))))
        let units = (1...3).map { SourceUnit(title: "Problem \($0)", first: 1, last: 1) }
        let sheet = try lib.save(Record(title: "Tutorial", content: .source(Source(pages: 1, units: units)), goals: [goal.id]))
        var rows = [Saved]()
        for (i, unit) in units.enumerated() {
            var exercise = Exercise(prompt: "Problem \(i + 1)", source: sheet.reference(page: 1, unit: unit.id))
            exercise.working.work = "Working for exercise \(i + 1)"
            _ = try exercise.submit()
            rows.append(try lib.save(Record(title: exercise.prompt, content: .exercise(exercise), goals: [goal.id])))
        }
        let state = try lib.read()
        let outside = try lib.save(Record(title: "Another goal", content: rows[1].record.content))
        var request = ContextRequest(goal: goal.id, selection: sheet.reference(page: 1, unit: units[1].id),
                                     question: "Check tutorial problem 2.", fullWorkspace: true)
        let exact = try request.assemble(in: lib, state: state)
        XCTAssertTrue(exact.text.contains("Working for exercise 2"))
        XCTAssertFalse(exact.text.contains("Working for exercise 1"))
        XCTAssertFalse(exact.text.contains("Working for exercise 3"))
        XCTAssertFalse(exact.text.contains("On this page: Problem 3"))
        XCTAssertNil(exact.revisions[rows[0].id])
        XCTAssertEqual(exact.revisions[rows[1].id], rows[1].revision)
        request.additional = [rows[2].id]
        let attached = try request.assemble(in: lib, state: state)
        XCTAssertTrue(attached.text.contains("Working for exercise 3"))
        request.additional = []
        request.selection = sheet.reference(page: 1)
        let page = try request.assemble(in: lib, state: state)
        for row in rows { XCTAssertEqual(page.revisions[row.id], row.revision) }
        request.selection = rows[1].ref
        let direct = try request.assemble(in: lib, state: state)
        XCTAssertTrue(direct.text.contains("Working for exercise 2"))
        XCTAssertNil(direct.revisions[rows[0].id])
        XCTAssertNil(direct.revisions[rows[2].id])
        request.selection = sheet.reference(page: 1, unit: units[1].id)
        request.fullWorkspace = false
        let scoped = try request.assemble(in: lib, state: lib.read())
        XCTAssertNil(scoped.revisions[outside.id])
        XCTAssertEqual(scoped.revisions[rows[1].id], rows[1].revision)
    }

    func testPageLessonReachesLateStepsAndKeepsAttachedEvidence() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = try Library(dir, create: true)
        let id = UUID()
        let units = (1...32).map { SourceUnit(title: "Topic \($0)", first: $0, last: $0) }
        let book = try lib.save(Record(title: "Lecture text", content: .source(Source(pages: 32, units: units)), goals: [id]))
        let steps = units.map { unit in
            Milestone(title: "Explore topic \(unit.first)", reason: String(repeating: "Background. ", count: 12),
                      source: book.reference(page: unit.first, unit: unit.id))
        }
        let selection = book.reference(page: 27, unit: units[26].id, quote: "Let G act on X.")
        let block = Block(text: "Use left cosets", citations: [selection])
        let note = try lib.save(Record(title: "Conventions", content: .note(Note(blocks: [block])), goals: [id]))
        let extra = try lib.save(Record(title: "Attachment", content: .note(Note(blocks: [Block(text: "Extra condition")]))))
        for n in 1...12 {
            _ = try lib.save(Record(title: "Lecture on lifts \(n)", content: .source(Source(pages: 2)), goals: [id]))
        }
        let excluded = try lib.save(Record(title: "Private lecture on lifts", content: .source(Source(pages: 1)), goals: [id]))
        let goal = Goal(objective: "Study symmetries", notation: "Act on the left.", path: steps, guidance: "Keep one example.")
        _ = try lib.save(Record(id: id, title: "Actions", content: .goal(goal)))
        var request = ContextRequest(goal: id, selection: selection, additional: [extra.id], excluded: [excluded.id],
                                     question: "Explain the lifts on this lecture page.", fullWorkspace: true)
        let state = try lib.read()
        let context = try request.assemble(in: lib, state: state)
        XCTAssertEqual(context.selection, selection)
        XCTAssertTrue(context.text.contains("Act on the left."))
        XCTAssertTrue(context.text.contains("Keep one example."))
        XCTAssertTrue(context.text.contains("Explore topic 27"))
        XCTAssertFalse(context.text.contains("Explore topic 1 ·"))
        XCTAssertFalse(context.text.contains("Topic 1\n"))
        XCTAssertTrue(context.text.contains("Use left cosets"))
        XCTAssertTrue(context.text.contains("Extra condition"))
        XCTAssertEqual(context.revisions[note.id], note.revision)
        XCTAssertNil(context.revisions[excluded.id])
        XCTAssertLessThanOrEqual(context.excerpts.filter { $0.title.hasPrefix("Lecture on lifts") }.count, 3)
        XCTAssertGreaterThanOrEqual(context.omitted, 9)
        request.question = "Review my whole study plan and outline the chapters."
        let plan = try request.assemble(in: lib, state: state)
        XCTAssertTrue(plan.text.contains("Explore topic 1 ·"))
        XCTAssertTrue(plan.text.contains("Explore topic 8 ·"))
        XCTAssertGreaterThan(plan.text.count, context.text.count)
    }

    func testReadingUsesSelectedEditionAndPassageSpecificCorrection() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = try Library(dir, create: true)
        let unit = SourceUnit(title: "Symmetries", first: 1, last: 1)
        var book = Source(filename: "chapter.txt", original: try lib.vault.put(Data("First printing".utf8)), pages: 1, units: [unit])
        let first = try lib.save(Record(title: "Groups", content: .source(book)))
        let other = Source(filename: "lemma.txt", original: try lib.vault.put(Data("Assume normality".utf8)), pages: 1)
        let lemma = try lib.save(Record(title: "Amendment", content: .source(other)))
        book.substitutions = [.init(original: first.reference(page: 1, quote: "the disputed line"),
                                    alternative: lemma.reference(page: 1), reason: "Missing hypothesis")]
        var change = first.record
        change.content = .source(book)
        let corrected = try lib.save(change, base: first.revision)
        func context(_ passage: Reference, excluding: Set<UUID> = []) throws -> ContextManifest {
            try ContextRequest(selection: passage, excluded: excluding).assemble(in: lib, state: lib.read())
        }
        let reading = try context(first.reference(unit: unit.id))
        XCTAssertTrue(reading.text.contains("First printing"))
        XCTAssertTrue(reading.text.contains("Assume normality"))
        XCTAssertEqual(reading.revisions[first.id], first.revision)
        XCTAssertEqual(reading.headsAtLaunch?[first.id], corrected.revision)
        XCTAssertFalse(try context(first.reference(page: 1, quote: "another statement")).text.contains("Assume normality"))
        XCTAssertFalse(try context(first.reference(page: 1), excluding: [lemma.id]).text.contains("Assume normality"))
        book.original = try lib.vault.put(Data("Second printing".utf8))
        change.content = .source(book)
        let next = try lib.save(change, base: corrected.revision)
        XCTAssertFalse(try context(first.reference(page: 1)).text.contains("Second printing"))
        XCTAssertFalse(try context(next.reference(page: 1)).text.contains("Assume normality"))
    }

    func testReadingGapCannotBecomeACompletionOrWidenTheSelection() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = try Library(dir, create: true)
        let unit = SourceUnit(title: "Definitions", first: 1, last: 1)
        let book = Source(filename: "lecture.txt", original: try lib.vault.put(Data("Cosets".utf8)), pages: 2, units: [unit])
        let companion = try lib.save(Record(title: "Lecture", content: .source(book)))
        let link = companion.reference(page: 1, unit: unit.id)
        let outside = companion.reference(page: 2, unit: unit.id)
        let step = Milestone(title: "Return to cosets", source: link, stage: .revisit)
        let goal = try lib.save(Record(title: "Algebra", content: .goal(Goal(path: [step]))))
        let state = try lib.read()
        XCTAssertThrowsError(try ContextRequest(selection: outside).assemble(in: lib, state: state))
        let context = try ContextRequest(goal: goal.id, companions: [link]).assemble(in: lib, state: state)
        XCTAssertNil(context.revisions[companion.id])
        let tools = WorkspaceTools(library: lib, task: UUID(), context: context, mode: .teach, options: AgentOptions(), hooks: AgentHooks())
        let input: ProviderJSON = .object(["record": .string(companion.id.uuidString), "page": .string("2")])
        do {
            _ = try await tools.passage(input, reason: "Read further")
            XCTFail("Only the attached page is available.")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Skipped")) }
        do {
            _ = try await tools.reviseReading(.object(["step": .string(step.id.uuidString), "revision": .string(goal.revision),
                                                      "stage": .string("Completed"), "why": .string("We discussed it.")]))
            XCTFail("The learner decides when a reading is complete.")
        } catch { XCTAssertTrue(error.localizedDescription.contains("reader")) }
        XCTAssertEqual(try lib.get(goal.id).revision, goal.revision)
    }

    func testTwoChatsOneRecordAndIndependentReReading() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = try Library(dir, create: true)
        let goal = try lib.save(Record(title: "Linear maps", content: .goal(Goal(notation: "basis B", questions: "What is the kernel?"))))
        let session = Session(library: lib, hooks: AgentHooks(settings: { AgentOptions() }))
        func teach(_ question: String, separate: Bool = false) async throws -> UUID {
            let turn = Turn(mode: .teach, question: question, answer: "The kernel consists of vectors sent to zero.", status: .finished)
            let chat = try lib.save(Record(title: question, content: .conversation(Dialogue(turns: [turn], separateStudy: separate)), goals: [goal.id]))
            let saved = try await session.retain(turn, chat: chat, settings: AgentOptions(), previous: lib.read(),
                                                 context: ContextRequest(goal: goal.id, chat: chat.id))
            let linked = try XCTUnwrap(saved.record.content.conversation?.turns.last?.changes?.last)
            let version = try lib.dereference(linked.saved)
            if let before = linked.original {
                let old = try lib.dereference(before)
                XCTAssertEqual(version.parents, [old.revision])
                let delta = try RevisionDiff(old, version)
                XCTAssertGreaterThan(delta.added, 0)
                XCTAssertTrue(delta.lines.contains { $0.before == nil && $0.text.contains(question) })
                XCTAssertFalse(delta.lines.contains { $0.after == nil })
            }
            return try XCTUnwrap(saved.record.content.conversation?.study)
        }
        let first = try await teach("Define the kernel")
        let second = try await teach("Use a two by two matrix")
        let third = try await teach("A new approach", separate: true)
        XCTAssertEqual(first, second)
        XCTAssertNotEqual(first, third)
        let reopened = try Library(dir)
        let state = try reopened.read()
        let sections = try XCTUnwrap(state.current[first]?.record.content.note?.blocks)
        XCTAssertEqual(sections.count, 4)
        XCTAssertEqual(Set(sections.flatMap(\.citations).map(\.record)).count, 2)
        let manifest = try ContextRequest(goal: goal.id, excluded: [third]).assemble(in: reopened, state: state)
        XCTAssertTrue(manifest.text.contains("basis B"))
        XCTAssertTrue(manifest.text.contains("Use a two by two matrix"))
        XCTAssertFalse(manifest.text.contains("A new approach"))
        XCTAssertEqual(manifest.revisions.count, 2)
    }
}
