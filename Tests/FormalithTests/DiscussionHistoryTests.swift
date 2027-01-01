import Foundation
import XCTest
@testable import Formalith

final class DiscussionHistoryTests: XCTestCase {
    private let paper = UUID()
    private let padding = String(repeating: "A long calculation. ", count: 360)

    private func numbered(_ count: Int) -> [Turn] {
        (1...count).map { n in
            Turn(mode: .teach, question: "Tutorial 7, problem \(n). Find the gradient.",
                 answer: "Method \(n).\n\(padding)\nResult \(n).",
                 passage: Reference(record: paper, revision: "original", page: n), status: .finished)
        }
    }

    private func history(_ turns: [Turn], _ prompt: String, excluding: Set<UUID> = []) throws -> String {
        let chat = Saved(record: Record(title: "Tutorial", content: .conversation(Dialogue(turns: turns))),
                         revision: "recorded", date: .now, author: "You")
        var index = CitationIndex()
        let manifest = ContextManifest(workspace: UUID(), goal: nil, excluded: excluding)
        let body = manifest.discussion(chat, index: &index, question: prompt)
        XCTAssertLessThanOrEqual(body.count, 10_000)
        for section in body.matches(of: #/(\[\[H\d+\]\]) Learner: (.+)/#) {
            let target = try index.exact(String(section.1))
            XCTAssertEqual(target.record, chat.id)
            XCTAssertEqual(target.revision, "recorded")
            XCTAssertEqual(turns.first { $0.id == target.block }?.question, String(section.2))
        }
        XCTAssertTrue(body.isEmpty || body.contains("[[H"))
        return body
    }

    func testFindAPageOrProblemInAFullLecture() {
        var turns = numbered(30)
        let whole = SelectionRegion(x: 0, y: 0, width: 1, height: 1, snapshot: "page")
        func page(_ n: Int) -> Reference {
            Reference(record: paper, revision: "original", page: n, region: whole, sourceTitle: "Symmetry")
        }
        turns[0].passage = page(13)
        turns[0].companions = [page(14), page(15)]
        turns[0].question = "Teach this reading, including the vector example."
        turns[0].answer = "The first point.\n### PDF p. 13 (printed p. 86) — Orbits in $GL_2$ [[R1:p13]]\nExample."
        turns[1].answer = "## (a)\nSteps\n## 2(b)(ii)\n## ii.b(1)"
        let items = turns.enumerated().map { DiscussionEntry($0.element, at: $0.offset) }
        XCTAssertEqual(items.first?.caption, "pp. 13–15 · Symmetry")
        XCTAssertEqual(items.first?.title, "Orbits in GL₂")
        XCTAssertEqual(items.last?.caption, "Q30 · p. 30")
        XCTAssertEqual(items[1].title, turns[1].question)
        XCTAssertEqual(items.map(\.number), Array(1...30))
        for query in ["orbits", "13–15", "Vector example", "symmetry"] {
            XCTAssertEqual(items.filter { $0.matches(query) }.map(\.id), [turns[0].id])
        }
        for query in ["14", "page 14", "p. 14"] {
            XCTAssertEqual(items.filter { $0.matches(query) }.map(\.id), [turns[0].id, turns[13].id])
        }
        XCTAssertEqual(items.filter { $0.matches("The first point") }.map(\.id), [turns[0].id])
        XCTAssertEqual(items.filter { $0.matches("Q29") }.map(\.id), [turns[28].id])
        XCTAssertEqual(items.filter { $0.matches("") }.count, 30)
        turns[0].companions = [page(17)]
        turns[0].status = .failed
        let interrupted = DiscussionEntry(turns[0], at: 0)
        XCTAssertEqual(interrupted.caption, "Failed · p. 13 · Symmetry")
        XCTAssertEqual(interrupted.title, turns[0].question)
    }

    func testComparesEarlyProblemsWithoutLosingTheirResultsOrTheLatestWork() throws {
        let turns = numbered(24)
        for prompt in ["Check the solutions for problems 1, 2, 3. Compare with our earlier work.",
                       "Can you compare Q1–3 with the solutions?", "Review questions 1, 2 and 3."] {
            let text = try history(turns, prompt)
            for i in [1, 2, 3, 24] {
                XCTAssertTrue(text.contains("Method \(i)."), "\(prompt) · \(i)")
                XCTAssertTrue(text.contains("Result \(i)."), "\(prompt) · \(i)")
            }
            XCTAssertFalse(text.contains("Method 11."))
            XCTAssertTrue(text.contains("omitted"))
        }
        let latest = try history(turns, "Go on.")
        XCTAssertTrue(latest.contains("Result 24."))
        XCTAssertFalse(latest.contains("Method 1."))
    }

    func testACrossPageComparisonCanReadBothArgumentsWithoutSearching() {
        let prompt = "Check each part of the issued solution against our earlier walkthrough."
        var turns = numbered(10)
        for index in [1, 2] {
            let side = String(repeating: "∇", count: index == 1 ? 1_400 : 2_350)
            turns[index].answer = side + " justified move \(index + 1) " + side + " [[R1]]"
            turns[index].inlineLinks = [InlineLink(text: "[[R1]]", label: "Equation from the exam",
                                                   targets: [turns[index].passage].compactMap { $0 })]
        }
        func compare(_ question: String = prompt, excluding: Set<UUID> = []) -> String {
            let chat = Saved(record: Record(title: "Test", content: .conversation(Dialogue(turns: turns))),
                             revision: "exam", date: .now, author: "You")
            let manifest = ContextManifest(workspace: UUID(), goal: nil, excluded: excluding)
            var index = CitationIndex()
            return manifest.discussion(chat, index: &index, question: question, problemsOnPages: [2, 3])
        }
        let body = compare()
        XCTAssertTrue(body.contains("justified move 2"))
        XCTAssertTrue(body.contains("justified move 3"))
        XCTAssertFalse(body.contains("middle omitted"))
        XCTAssertFalse(body.contains("problem 10."))
        XCTAssertFalse(body.contains("[[R1]]"))
        XCTAssertTrue(body.contains("[[H1]] Learner: Tutorial 7, problem 3."))
        XCTAssertLessThanOrEqual(body.utf8.count, 26_000)
        XCTAssertTrue(compare(excluding: [paper]).isEmpty)
        XCTAssertLessThanOrEqual(compare("Explain the substitution.").utf8.count, 10_000)
        XCTAssertLessThanOrEqual(compare("Compare the whole paper against our earlier solutions.").utf8.count, 10_000)
        turns[1].answer = String(repeating: "a", count: 40_000) + " first result"
        turns[2].answer = String(repeating: "b", count: 40_000) + " second result"
        let long = compare()
        XCTAssertLessThanOrEqual(long.utf8.count, 26_000)
        XCTAssertTrue(long.contains("first result"))
        XCTAssertTrue(long.contains("second result"))
        turns[2].status = .failed
        XCTAssertLessThanOrEqual(compare().utf8.count, 10_000)
        XCTAssertFalse(compare().contains("second result"))
    }

    func testSolutionHeadingsChooseTheOriginalWorkWithinTheSameHistoryBudget() throws {
        var turns = numbered(12)
        for index in turns.indices {
            turns[index].answer = String(repeating: "a", count: 1_300) + " critical line \(index + 1) " +
                                 String(repeating: "b", count: 1_300)
        }
        let prompt = "Check each part of the issued solution against our earlier walkthrough."
        turns += [Turn(mode: .discuss, question: "Check the solution for problem 2 against our earlier work.",
                       answer: padding, status: .finished)]
        let chat = Saved(record: Record(title: "Midterm", content: .conversation(Dialogue(turns: turns))),
                         revision: "exam", date: .now, author: "You")
        let manifest = ContextManifest(workspace: UUID(), goal: nil)
        var index = CitationIndex()
        let body = manifest.discussion(chat, index: &index, question: prompt, problemsOnPages: [2, 3])
        XCTAssertLessThanOrEqual(body.utf8.count, 10_000)
        XCTAssertTrue(body.contains("critical line 2 "))
        XCTAssertTrue(body.contains("critical line 3 "))
        XCTAssertFalse(body.contains("critical line 11 "))
        XCTAssertFalse(body.contains("problem 12."))
        XCTAssertEqual(body.matches(of: #/\[\[H\d+\]\]/#).count, 2)
        let whole = DiscussionHistory(turns, question: "Compare the entire answer key with our earlier work.",
                                      problemsOnPages: [2, 3]) { _ in true }
        XCTAssertTrue(whole.focused.isEmpty)
        XCTAssertTrue(whole.recent.contains(11))
        XCTAssertTrue(try body.matches(of: #/\[\[H\d+\]\]/#).contains {
            try index.exact(String($0.0)).block == turns[1].id
        })
        let explicit = DiscussionHistory(turns, question: "Check problem 7 against our earlier solution.",
                                         problemsOnPages: [2, 3]) { _ in true }
        XCTAssertEqual(explicit.focused, [6])
        let unrequested = DiscussionHistory(turns, question: "Teach this next page.", problemsOnPages: [2, 3]) { _ in true }
        XCTAssertTrue(unrequested.focused.isEmpty)
        let excluded = DiscussionHistory(turns, question: prompt, problemsOnPages: [2, 3]) { $0.id != turns[1].id }
        XCTAssertEqual(excluded.focused, [2])
    }

    func testAContinuedSolutionOnlyUsesAlreadyAttachedHeadingsFromTheSameEdition() throws {
        let full = SelectionRegion(x: 0, y: 0, width: 1, height: 1, snapshot: "seen")
        func page(_ n: Int) -> Reference { Reference(record: paper, revision: "one", page: n, region: full) }
        let previous = Turn(mode: .discuss, question: "Read the solutions.", answer: "Previous text.",
                            passage: page(4), companions: [page(5)], status: .finished)
        let prompt = "Check the issued solutions against our earlier walkthrough."
        var manifest = ContextManifest(workspace: UUID(), goal: nil, selection: page(6), companions: [page(7), page(8)])
        var read = Set<Int>()
        func selected(_ prior: Turn, _ question: String = "Check the issued solutions against our earlier walkthrough.") -> Set<Int> {
            read = []
            return manifest.problemHeadings(for: question, after: [prior]) { number in
                read.insert(number)
                return [4: "QUESTION 1", 5: "PROBLEM 2\nPoint value", 6: "(b) Continued", 7: "See Problem 99 here.",
                        8: "Question 3 (10 marks)\nExercise 1.4\n4. Incorrect bounds"][number]
            }
        }
        XCTAssertEqual(selected(previous, prompt), [2, 3])
        XCTAssertEqual(read, [5, 6, 7, 8])
        var other = previous
        other.passage?.revision = "older"
        other.companions?[0].revision = "older"
        XCTAssertEqual(selected(other), [3])
        XCTAssertFalse(read.contains(5))
        other = previous
        other.status = .cancelled
        XCTAssertEqual(selected(other), [3])
        XCTAssertEqual(manifest.problemHeadings(for: prompt, after: [previous, other]) { $0 == 5 ? "QUESTION 2" : nil }, [])
        other = previous
        other.passage?.region?.height = 0.5
        XCTAssertEqual(selected(other), [3])
        XCTAssertEqual(selected(previous, "Read the new pages."), [])
        XCTAssertTrue(read.isEmpty)
        manifest.excluded = [paper]
        XCTAssertEqual(selected(previous), [])
        XCTAssertTrue(read.isEmpty)
        manifest.excluded = nil
        manifest.selection?.region?.width = 0.5
        XCTAssertEqual(selected(previous), [])
        XCTAssertTrue(read.isEmpty)
    }

    func testEarlierDirectionPointsToItsOwnExchangeEvenWhenTheWorksheetNumbersRepeat() throws {
        var turns = numbered(30)
        turns[1].question = "Problem 8 is unclear."
        turns[22].question = turns[1].question
        let prompt = turns[1].replyLead(in: turns) + "Why?"
        XCTAssertTrue(prompt.hasPrefix("About reply 2 in this chat"))
        let history = DiscussionHistory(turns, question: prompt) { _ in true }
        XCTAssertEqual(history.focused.first, 1)
        let plan = PlanPrompt(question: prompt, mode: .teach, history: turns)
        XCTAssertTrue(plan.recent.contains { $0.id == turns[1].id })
        XCTAssertTrue(turns[29].replyLead(in: turns).isEmpty)
        let excluded = DiscussionHistory(turns, question: prompt) { $0.id != turns[1].id }
        XCTAssertFalse(excluded.focused.contains(1))
    }

    func testPageIncludesTheCompanionAndFirstQuestionHasPriorityOverLaterPageNumbers() throws {
        var turns = numbered(30)
        turns[0].companions = [Reference(record: paper, revision: "original", page: 91)]
        for q in ["Go back to page 91.", "How did you do the first question on pages 1–2?"] {
            let text = try history(turns, q)
            XCTAssertTrue(text.contains("Result 1."))
        }
        XCTAssertFalse(try history(turns, "Differentiate the function at x = 1.").contains("Method 1."))
    }

    func testASelectedReadingDoesNotRecallTheSamePageFromAnotherBook() {
        let turns = numbered(20)
        let prompt = "Revisit PDF pp. 2–4."
        let book = DiscussionHistory(turns, question: prompt, source: paper) { _ in true }
        XCTAssertEqual(Set(book.focused), [1, 2, 3])
        let unrelated = DiscussionHistory(turns, question: prompt, source: UUID()) { _ in true }
        XCTAssertTrue(unrelated.focused.isEmpty)
        XCTAssertTrue(DiscussionHistory(turns, question: "Review Exercise 2.3.") { _ in true }.focused.isEmpty)
    }

    func testExplicitRecallCannotSelectExcludedInterruptedOrUnsentWork() throws {
        var turns = numbered(22)
        let secret = UUID()
        turns[0].consultedRecords = [secret]
        turns[1].status = .cancelled
        turns[2].answer = ""
        turns[3].status = .failed
        turns[4].status = .started
        let text = try history(turns, "Compare problems 1 to 6.", excluding: [secret])
        XCTAssertTrue(text.contains("Result 6."))
        for n in 1...5 { XCTAssertFalse(text.contains("problem \(n).")) }
        XCTAssertFalse(try history(turns, "Return to the first question.", excluding: [secret]).contains("Result 1."))
    }

    func testPhoneRetainsTheEndOfARepeatedlyLongAnswerAndAnEarlierProblem() throws {
        var turns = numbered(21)
        turns[20].answer = "Start here. " + String(repeating: "∇𝑥", count: 8_000) + " End here."
        let prompt = PlanPrompt(question: "Compare Q2 with our last answer.", mode: .discuss, history: turns)
        let slice = prompt.recent
        XCTAssertTrue(slice.contains { $0.answer.contains("Result 2.") })
        XCTAssertEqual(slice.last?.id, turns.last?.id)
        XCTAssertTrue(slice.last?.answer.hasPrefix("Start here.") == true)
        XCTAssertTrue(slice.last?.answer.hasSuffix("End here.") == true)
        XCTAssertLessThanOrEqual(slice.count, 6)
        XCTAssertLessThanOrEqual(slice.reduce(0) { $0 + $1.answer.utf8.count + $1.question.utf8.count }, 28_000)
        XCTAssertFalse(slice.contains { $0.answer.contains("�") })
    }
}
