import XCTest
import Providers
@testable import Formalith

final class WorkspaceOverviewTests: XCTestCase {
    func testInheritedFilingIsDistinctEvenForSharedNotesAndArchivedWork() {
        var state = LibraryState()
        func add(_ record: Record) -> UUID {
            state.current[record.id] = Saved(record: record, revision: "v", date: Date(), author: "You")
            return record.id
        }
        let subject = add(Record(title: "Algebra", content: .subject(Subject())))
        let part = add(Record(title: "Fields", content: .subject(Subject(parent: subject))))
        let goal = add(Record(title: "Galois theory", content: .goal(Goal()), subjects: [part]))
        let child = add(Record(title: "Examples", content: .goal(Goal(parent: goal))))
        let note = add(Record(title: "Frobenius", content: .note(Note()), goals: [child, goal], subjects: [part]))
        let chat = add(Record(title: "Why?", content: .conversation(Dialogue()), goals: [child]))
        let other = add(Record(title: "Question", content: .exercise(Exercise())))
        _ = add(Record(title: "Old", content: .note(Note()), subjects: [subject], archived: true))
        let overview = WorkspaceOverview(state)
        XCTAssertEqual(overview.subjects.map(\.id), [subject, part])
        XCTAssertEqual(overview.subjects.map(\.depth), [0, 1])
        XCTAssertEqual(overview.subjects.map(\.shortSummary), [
            "1 subfield · 4 items in total", "2 goals · 1 note · 1 other item"
        ])
        for shelf in overview.subjects {
            XCTAssertEqual(Set(shelf.items.map(\.id)), [goal, child, note, chat])
            XCTAssertEqual(shelf.items.count, 4)
        }
        XCTAssertEqual(overview.unfiled.map(\.id), [other])
        XCTAssertFalse(overview.recent.contains { $0.kind == .goal })
    }

    func testGroupByKeepsSeparateBranchesAndInheritsFromParentGoals() throws {
        var state = LibraryState()
        func add(_ title: String, _ content: Content, goals: [UUID] = [], subjects: [UUID] = [], archived: Bool = false) -> Saved {
            let item = Saved(record: Record(title: title, content: content, goals: goals, subjects: subjects, archived: archived),
                             revision: "r", date: Date(), author: "You")
            state.current[item.id] = item
            return item
        }
        let algebra = add("Algebra", .subject(Subject()))
        let topology = add("Topology", .subject(Subject()))
        let one = add("Groups", .subject(Subject(parent: algebra.id)))
        let two = add("Groups", .subject(Subject(parent: topology.id)))
        let goal = add("Compare", .goal(Goal()), subjects: [algebra.id, one.id])
        let child = add("Compare", .goal(Goal(parent: goal.id)))
        let note = add("Overlap", .note(Note()), goals: [child.id, goal.id], subjects: [one.id, two.id])
        let source = add("Reference", .source(Source()), goals: [child.id])
        let hidden = add("Hidden", .subject(Subject()), archived: true)
        let outside = add("Other", .note(Note()), subjects: [hidden.id])
        let grouped = Filing.subject.groups([outside, note, source], in: state)
        XCTAssertEqual(grouped.map(\.name), ["Algebra › Groups", "Topology › Groups", "No subject"])
        XCTAssertEqual(grouped.map { $0.rows.map(\.id) }, [[note.id, source.id], [note.id], [outside.id]])
        XCTAssertEqual(Filing.subject.groups([note], in: state, subject: algebra.id).map(\.id), [one.id.uuidString])
        XCTAssertEqual(Filing.subject.groups([child], in: state).map(\.id), [one.id.uuidString])
        XCTAssertEqual(Set(Filing.goal.groups([note], in: state).map(\.id)), [goal.id.uuidString, child.id.uuidString])
        XCTAssertEqual(Filing.goal.groups([note], in: state, goal: goal.id).map(\.id), [goal.id.uuidString])
        let shelf = try XCTUnwrap(WorkspaceOverview(state).subjects.first { $0.id == one.id })
        XCTAssertEqual(shelf.contents.map(\.kind), [.goal, .source, .note])
        XCTAssertEqual(shelf.contents.first?.rows.count, 2)
    }

    func testAnAssignedReadingAppearsWithItsGoalWithoutExpandingTheAgentScope() throws {
        var state = LibraryState()
        @discardableResult func add(_ title: String, _ content: Content, subjects: [UUID] = [], archived: Bool = false) -> Saved {
            let record = Record(title: title, content: content, subjects: subjects, archived: archived)
            let item = Saved(record: record, revision: "r", date: Date(), author: "You")
            state.current[record.id] = item
            return item
        }
        let subject = add("Algebra", .subject(Subject()))
        let article = add("Notes", .source(Source()))
        let companion = add("Examples", .source(Source()))
        let unused = add("Other paper", .source(Source()))
        let step = Milestone(title: "Orbits", source: article.ref, companions: [companion.ref], stage: .reading)
        let goal = add("Actions", .goal(Goal(path: [step], primarySource: article.id)), subjects: [subject.id])
        add("Old plan", .goal(Goal(primarySource: unused.id)), subjects: [subject.id], archived: true)
        let overview = WorkspaceOverview(state)
        let inShelf = try XCTUnwrap(overview.subjects.first).items
        XCTAssertEqual(Set(inShelf.map(\.id)), [article.id, companion.id, goal.id])
        XCTAssertEqual(inShelf.count, 3)
        XCTAssertEqual(overview.unfiled.map(\.id), [unused.id])
        let readings = [article, companion, unused]
        let grouped = Filing.goal.groups(readings, in: state)
        XCTAssertEqual(grouped.map(\.name), ["Actions", "Independent work"])
        XCTAssertEqual(grouped.first?.rows.map(\.id), [article.id, companion.id])
        XCTAssertEqual(Filing.subject.groups(readings, in: state).map(\.name), ["Algebra", "No subject"])
        XCTAssertFalse(article.record.belongs(to: goal.id))
        XCTAssertFalse(companion.record.belongs(to: goal.id))
    }

    func testNextActionsComeFromUnfinishedWorkAndKeepTheExactStep() throws {
        let revisit = Milestone(title: "Ker and image", stage: .revisit)
        var state = LibraryState()
        @discardableResult func add(_ title: String, _ content: Content, goals: [UUID] = []) -> Saved {
            let item = Saved(record: Record(title: title, content: content, goals: goals),
                             revision: "r", date: Date(), author: "You")
            state.current[item.id] = item
            return item
        }
        let goal = add("Maps", .goal(Goal(path: [revisit, Milestone(title: "Surjectivity", stage: .reading)])))
        let other = add("Topology", .goal(Goal(path: [Milestone(title: "Limits", stage: .reading)])))
        let note = add("Notes", .note(Note(draft: true)), goals: [goal.id, other.id])
        let draft = add("Exercise 3", .exercise(Exercise(prompt: "Find a basis.", draft: .init(work: "Let v be..."))), goals: [goal.id])
        let waiting = add("Missing", .note(Note(draft: true)))
        state.waiting[waiting.id] = ["preview"]
        add("Closed", .exercise(Exercise(prompt: "Done", open: false)))
        add("Unstarted", .exercise(Exercise(prompt: "Which map?")), goals: [other.id])
        let home = WorkspaceOverview(state)
        XCTAssertEqual(home.featuredGoal(lastOpened: draft.id)?.id, goal.id)
        XCTAssertEqual(home.featuredGoal(choice: other.id, lastOpened: draft.id)?.id, other.id)
        let queue = home.suggestions(for: goal.id)
        XCTAssertEqual(queue.first?.target, draft.ref)
        XCTAssertEqual(queue.first?.action, "Finish an attempt")
        XCTAssertEqual(queue.map(\.target), [draft.ref, goal.reference(block: revisit.id), note.ref])
        XCTAssertTrue(home.suggestions(for: other.id).contains { $0.action == "Try an exercise" })
        XCTAssertTrue(home.matches("Exercise 3").contains { $0.id == draft.id })
        XCTAssertTrue(home.matches("work that is missing").isEmpty)
        XCTAssertTrue(WorkspaceOverview(LibraryState()).suggestions(for: nil).isEmpty)
    }

    func testRoadmapResumesTheActualActiveStepBeforeAnEarlierQueuedStep() {
        let goal = Goal(path: [Milestone(title: "Later"), Milestone(title: "Check", stage: .revisit),
                               Milestone(title: "Lemma 4", stage: .reading), Milestone(title: "Done", stage: .done)])
        XCTAssertEqual(goal.resumeStep?.title, "Lemma 4")
        XCTAssertEqual(Goal(path: [Milestone(title: "Covered", stage: .discussed)]).resumeStep, nil)
    }

    func testCompactTitlesPreserveResultsAndDistinctTabIdentityWithoutChangingSources() {
        let long = "Teach me the proof of Theorem 6.2 in my paper for general GL_n over finite fields"
        var record = Record(title: long, content: .conversation(Dialogue()))
        XCTAssertTrue(record.displayTitle.contains("Theorem 6.2"))
        XCTAssertLessThanOrEqual(record.displayTitle.count, 36)
        XCTAssertEqual(record.title, long)
        record.shortTitle = "Hecke presentation"
        XCTAssertEqual(record.displayTitle, "Hecke presentation")
        XCTAssertEqual(StudyLabel.make("Step 7 · Count the intermediate flags"), "Count the intermediate flags")
        XCTAssertEqual(StudyLabel.make("SL₂(F₃)"), "SL₂(F₃)")
    }

    func testAutoTitlesUseTheWholeFirstQuestionAndHonorRenames() {
        let question = #"Why can I change $a$ to $ah$ when defining $(aH)(bH)=abH$? Use Lemma 2.1 from this passage."#
        let turn = Turn(mode: .teach, question: question, answer: "By normality.", status: .finished)
        var record = Record(title: question.clipped(65), content: .conversation(Dialogue(turns: [turn])))
        XCTAssertEqual(record.displayTitle, "Change a to ah")
        XCTAssertEqual(record.content.conversation?.turns.first?.question, question)
        record.title = "Representative independence"
        XCTAssertEqual(record.displayTitle, record.title)
        XCTAssertEqual(StudyLabel.question("Calculate 3^4-1. Then multiply it by 7."), "3⁴ − 1")
    }

    func testMobileAndMacAutoTitlesKeepUserRenamesAheadOfSuggestedLabels() {
        let question = "Why can I change a to ah when multiplying cosets? Please show the individual steps using the same symbols."
        var turn = Turn(mode: .teach, question: question, answer: "By normality.", status: .finished)
        var chat = Dialogue(turns: [turn])
        var record = Record(title: question, content: .conversation(chat))
        for limit in [65, 72, 80] {
            record.title = question.clipped(limit)
            XCTAssertEqual(record.displayTitle, "Change a to ah")
        }
        turn.suggestions = ReplySuggestions(directions: ["Work it out.", "Use numbers.", "Let me try."],
                                            draft: "Show me why.", title: "Coset products")
        chat.turns = [turn]
        record.content = .conversation(chat)
        XCTAssertEqual(record.displayTitle, "Coset products")
        record.title = "Normality in S_3"
        XCTAssertEqual(record.displayTitle, "Normality in S₃")
        record.shortTitle = "S_3 cases"
        XCTAssertEqual(record.displayTitle, "S₃ cases")
    }

    func testUsageWindowsUseCalendarDaysAndKeepUnknownPricesOutOfTotals() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 12)))
        let first = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 4)))
        func entry(_ time: Date, _ model: String = "gpt-6.2-sol") -> UsageEntry {
            UsageEntry(id: UUID(), date: time, purpose: .answer, route: .subscription, model: model,
                       samples: [TokenUsage(model: model, input: 10, cached: 2, output: 4)], status: "finished")
        }
        let data = [entry(first.addingTimeInterval(-1)), entry(first), entry(now, "unknown"), entry(now.addingTimeInterval(1))]
        let week = UsageWindow(data, period: .week, now: now, calendar: calendar)
        XCTAssertEqual(week.buckets.count, 7)
        XCTAssertEqual(week.buckets.first?.date, first)
        XCTAssertEqual(week.totals.total, 28)
        XCTAssertEqual(week.totals.cached, 4)
        XCTAssertEqual(week.totals.unpriced, 1)
        XCTAssertEqual(week.rows(by: .model).count, 2)
        XCTAssertEqual(week.rows(by: .day).count, 2)
        let today = UsageWindow(data, period: .day, now: now, calendar: calendar)
        XCTAssertEqual(today.entries.count, 1)
        XCTAssertNil(today.totals.equivalentUSD)
        XCTAssertEqual(today.buckets.last?.totals.total, 14)
    }
}
