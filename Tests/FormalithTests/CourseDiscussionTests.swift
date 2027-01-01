import Foundation
import XCTest
@testable import Formalith

final class CourseDiscussionTests: XCTestCase {
    private var folder: URL!
    private var library: Library!
    private var course: Saved!
    private var steps: [Milestone]!
    private var paper: Saved!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        library = try Library(folder, create: true)
        var source = Source(filename: "Lecture.pdf", original: try library.vault.put(Data("hard copy".utf8)), pages: 6)
        try source.transcribe(page: 2, recognized: nil, text: "Lines and planes")
        paper = try library.save(Record(title: "Reading", content: .source(source)))
        steps = [2, 4].map { Milestone(title: "Lecture", shortTitle: "Lines", source: paper.reference(page: $0)) }
        course = try library.save(Record(title: "Geometry", content: .goal(Goal(kind: .course, path: steps))))
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func discussion(_ index: Int) throws -> CourseDiscussion {
        try CourseDiscussion(goal: course.id, step: steps[index].id, in: library.read())
    }

    func testHomeResumesTheCourseChatWithItsOwnMaterialsAndNoInventedProgress() throws {
        let note = try library.save(Record(title: "Second notes", content: .note(Note()), goals: [course.id]))
        var chat = try discussion(1).record
        var content = try XCTUnwrap(chat.content.conversation)
        content.study = note.id
        content.turns = [Turn(mode: .teach, question: "Example?", answer: "Lines", status: .finished),
                         Turn(mode: .teach, question: "More?", answer: "Interrupted", status: .cancelled)]
        chat.content = .conversation(content)
        let saved = try library.save(chat)
        _ = try library.save(Record(title: "Unrelated", content: .note(Note()), goals: [course.id]))
        _ = try library.save(Record(title: "Newer", content: .conversation(Dialogue(turns: content.turns)), goals: [course.id]))
        let state = try library.read()
        let home = WorkspaceOverview(state).companions(of: course, in: state)
        XCTAssertEqual(home.map(\.target), [paper.reference(page: 4), note.ref, saved.ref])
        let guide = try XCTUnwrap(CourseGuide(course, in: state))
        XCTAssertEqual(guide.rows.map(\.step.id), steps.map(\.id))
        XCTAssertEqual(guide.current?.id, steps[1].id)
        XCTAssertEqual(guide.rows.map(\.replies), [0, 1])
        XCTAssertEqual(guide.rows[0].label, "Step 1")
        XCTAssertEqual(guide.rows[1].label, "Continue")
        XCTAssertEqual(guide.rows[1].note, note)
        XCTAssertTrue(guide.rows.allSatisfy { $0.step.stage == .next })
        XCTAssertEqual(guide.summary, "1 of 2 chats started")
        var historical = course!
        historical.revision = "older"
        XCTAssertNil(CourseGuide(historical, in: state))
        var pending = state
        pending.waiting[saved.id] = ["pending"]
        XCTAssertEqual(CourseGuide(course, in: pending)?.current?.id, steps[0].id)
        XCTAssertEqual(WorkspaceOverview(pending).companions(of: course, in: pending).map(\.target), [paper.reference(page: 2)])
    }

    func testPracticeStaysWithTheRightPaperAndEditionAndFollowsQuestionOrder() throws {
        func question(_ title: String, page: Int, goalID: UUID? = nil) throws -> Saved {
            let exercise = Exercise(prompt: "Choose the bounds", source: paper.reference(page: page))
            return try library.save(Record(title: title, content: .exercise(exercise), goals: [goalID ?? course.id]))
        }
        let tenth = try question("Set · Q10", page: 6)
        let second = try question("Set · Q2", page: 4)
        let first = try question("Set · Q1", page: 2)
        let other = try library.save(Record(title: "Another", content: .goal(Goal())))
        _ = try question("Other", page: 4, goalID: other.id)
        var state = try library.read()
        let shared = try XCTUnwrap(CourseGuide(course, in: state))
        XCTAssertEqual(shared.rows.map { $0.exercises.map(\.id) }, [[first.id], [second.id]])
        XCTAssertFalse(shared.represented.contains(tenth.id))
        var goal = try XCTUnwrap(course.record.content.goal)
        goal.path.removeLast()
        var updated = course.record
        updated.content = .goal(goal)
        course = try library.save(updated, base: course.revision)
        state = try library.read()
        let guide = try XCTUnwrap(CourseGuide(course, in: state))
        XCTAssertEqual(guide.rows.first?.exercises.map(\.id), [first.id, second.id, tenth.id])
        XCTAssertEqual(guide.summary, "0 of 1 chat started · 0 of 3 exercises attempted")
        let overview = WorkspaceOverview(state)
        XCTAssertEqual(overview.suggestions(for: course.id).first?.item.id, first.id)
        XCTAssertTrue(overview.recent.allSatisfy { !guide.represented.contains($0.id) || $0.kind == .source })
        XCTAssertEqual(guide.rows.first?.label, "Up next")
        state.current[tenth.id]?.record.archived = true
        state.waiting[second.id] = ["pending"]
        XCTAssertEqual(CourseGuide(course, in: state)?.rows.first?.exercises.map(\.id), [first.id])
        state.current[paper.id]?.revision = "new edition"
        XCTAssertTrue(try XCTUnwrap(CourseGuide(course, in: state)).rows[0].exercises.isEmpty)
    }

    func testIdenticalTitlesStaySeparateAcrossRenamesAndReordering() throws {
        let unrelated = try library.save(Record(title: "Lecture", content: .conversation(Dialogue()), goals: [course.id]))
        let first = try discussion(0)
        let second = try discussion(1)
        XCTAssertNil(first.existing)
        XCTAssertEqual(first.record.id, try discussion(0).record.id)
        XCTAssertNotEqual(first.record.id, unrelated.id)
        XCTAssertNotEqual(first.record.id, second.record.id)
        XCTAssertEqual(first.record.shortTitle, "Lines")
        XCTAssertEqual(first.record.content.conversation?.origin, course.reference(block: steps[0].id))
        let other = try library.save(Record(title: "Other", content: .goal(Goal(kind: .course, path: steps))))
        let copy = try CourseDiscussion(goal: other.id, step: steps[0].id, in: library.read())
        XCTAssertNotEqual(first.record.id, copy.record.id)
        let saved = try library.save(first.record)
        var renamed = course.record
        var goal = try XCTUnwrap(renamed.content.goal)
        goal.path[0].title = "Orthogonal projection"
        goal.path.reverse()
        renamed.content = .goal(goal)
        course = try library.save(renamed, base: course.revision)
        XCTAssertEqual(try discussion(0).existing, saved)
        XCTAssertNil(try discussion(1).existing)
        XCTAssertEqual(try discussion(0).passage, paper.reference(page: 2))
        XCTAssertEqual(try library.read().records(.conversation).count, 2)
    }

    func testExistingLinkedChatSurvivesSyncAndArchiveStartsANewOne() throws {
        var record = try discussion(1).record
        record.id = UUID()
        var thread = try XCTUnwrap(record.content.conversation)
        thread.turns = [Turn(mode: .teach, question: "What next?", passage: paper.reference(page: 5), status: .finished, chatID: record.id)]
        record.content = .conversation(thread)
        let saved = try library.save(record)
        let reopened = try Library(folder)
        let existing = try CourseDiscussion(goal: course.id, step: steps[1].id, in: reopened.read())
        XCTAssertEqual(existing.existing, saved)
        XCTAssertEqual(existing.passage, paper.reference(page: 5))
        var state = try library.read()
        state.conflicts[saved.id] = [saved]
        XCTAssertThrowsError(try CourseDiscussion(goal: course.id, step: steps[1].id, in: state))
        record.archived = true
        _ = try library.save(record, base: saved.revision)
        let replacement = try discussion(1)
        XCTAssertNil(replacement.existing)
        let canonical = try library.save(replacement.record)
        var archived = canonical.record
        archived.archived = true
        _ = try library.save(archived, base: canonical.revision)
        XCTAssertNotEqual(try discussion(1).record.id, canonical.id)
        XCTAssertTrue(try library.get(saved.id).record.archived)
    }

    func testCourseDraftsStayWithTheirStepAndAreAvailableByExplicitAttachment() async throws {
        let session = Session(library: library, hooks: AgentHooks(settings: { AgentOptions() }))
        func teach(_ i: Int, result: String) async throws -> Saved {
            let planned = try discussion(i)
            var record = planned.record
            var chat = try XCTUnwrap(record.content.conversation)
            let turn = Turn(mode: .teach, question: "Explain the step", answer: result,
                            passage: steps[i].source, status: .finished)
            chat.turns.append(turn)
            record.content = .conversation(chat)
            let entry = try library.save(record, base: planned.existing?.revision)
            let updated = try await session.retain(turn, chat: entry, settings: AgentOptions(),
                                                  previous: library.read(), context: ContextRequest(goal: course.id, chat: entry.id))
            return try library.get(XCTUnwrap(updated.record.content.conversation?.study))
        }
        let first = try await teach(0, result: "First construction")
        let second = try await teach(1, result: "Second construction")
        let again = try await teach(0, result: "An extension of the first")
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(first.id, again.id)
        XCTAssertEqual(again.record.content.note?.blocks.count, 4)
        XCTAssertEqual(second.record.content.note?.blocks.count, 2)
        let state = try library.read()
        var request = ContextRequest(goal: course.id, chat: try discussion(1).existing?.id,
                                     question: "Explain the step", fullWorkspace: true)
        let material = try request.assemble(in: library, state: state)
        XCTAssertTrue(material.text.contains("Second construction"))
        XCTAssertFalse(material.text.contains("First construction"))
        XCTAssertFalse(material.text.contains("extension of the first"))
        request.additional.insert(first.id)
        XCTAssertTrue(try request.assemble(in: library, state: state).text.contains("First construction"))
    }

    func testCourseHonorsAnExplicitDefaultStudyRecord() throws {
        let note = try library.save(Record(title: "One notebook", content: .note(Note(type: .study)), goals: [course.id]))
        var goal = try XCTUnwrap(course.record.content.goal)
        goal.study = note.id
        var record = course.record
        record.content = .goal(goal)
        _ = try library.save(record, base: course.revision)
        let first = try discussion(0)
        XCTAssertEqual(try library.read().studyRecord(goal: course.id, chat: first.record.content.conversation)?.id, note.id)
    }

    func testResumeFindsRecentStepWithoutClaimingCompletionOrResurrectingArchivedWork() throws {
        XCTAssertEqual(course.resumeStep(in: try library.read())?.id, steps[0].id)
        let second = try library.save(discussion(1).record)
        XCTAssertEqual(course.resumeStep(in: try library.read())?.id, steps[1].id)
        XCTAssertEqual(try library.get(course.id).record.content.goal?.path, steps)
        var state = try library.read()
        state.current[second.id]?.record.archived = true
        XCTAssertEqual(course.resumeStep(in: state)?.id, steps[0].id)
        var changed = course.record
        var goal = try XCTUnwrap(changed.content.goal)
        goal.path[1].stage = .done
        changed.content = .goal(goal)
        let latest = try library.save(changed, base: course.revision)
        XCTAssertEqual(latest.resumeStep(in: try library.read())?.id, steps[0].id)
        XCTAssertEqual(try library.courseExcerpt(paper.reference(page: 2)), "[Manual transcription]\nLines and planes")
        XCTAssertNil(try library.courseExcerpt(paper.reference(page: 4)))
        XCTAssertThrowsError(try library.courseExcerpt(paper.reference(page: 9)))
        XCTAssertEqual(try library.courseExcerpt(paper.reference(page: 2, quote: "Lines")), "Lines")
    }

    @MainActor func testExcludedReadingDoesNotReappearWhenResuming() throws {
        let desk = Desk()
        desk.library = library
        desk.state = try library.read()
        desk.openCourseChat(course.id, step: steps[0].id)
        desk.excludedContext.insert(paper.id)
        desk.attachment = nil
        desk.composer = ""
        desk.openCourseChat(course.id, step: steps[1].id)
        desk.openCourseChat(course.id, step: steps[0].id)
        XCTAssertNil(desk.attachment)
        XCTAssertNil(desk.referencePane)
        XCTAssertTrue(desk.excludedContext.contains(paper.id))
        XCTAssertEqual(desk.chat?.record.content.conversation?.turns.count, 0)
    }

    @MainActor func testPracticeResumesOnlyItsStepAndPreservesUnsentDrafts() throws {
        func problem(_ page: Int) throws -> Saved {
            let exercise = Exercise(prompt: "Justify the substitution", source: paper.reference(page: page))
            return try library.save(Record(title: "Problem \(page)", content: .exercise(exercise), goals: [course.id]))
        }
        let first = try problem(2), second = try problem(4)
        let one = try discussion(0), two = try discussion(1)
        let desk = Desk()
        desk.library = library
        desk.state = try library.read()
        desk.visit(.item(first.id))
        XCTAssertNil(desk.activeChat)
        XCTAssertEqual(desk.composerKey.chat, one.record.id)
        desk.composer = "Unfinished question"
        desk.visit(.item(second.id))
        XCTAssertEqual(desk.composerKey.chat, two.record.id)
        XCTAssertTrue(desk.composer.isEmpty)
        try desk.preparePractice(second.id)
        XCTAssertEqual(desk.attachment?.record, second.id)
        XCTAssertEqual(desk.mode, .hint)
        XCTAssertEqual(desk.composer, PracticeQuestion.hint)
        desk.back()
        XCTAssertEqual(desk.composer, "Unfinished question")
        XCTAssertNil(desk.attachment)
        XCTAssertThrowsError(try desk.preparePractice(first.id))
        XCTAssertEqual(desk.composer, "Unfinished question")
        XCTAssertTrue(try library.read().records(.conversation).isEmpty)
        desk.visit(.item(second.id))
        XCTAssertEqual(desk.composer, PracticeQuestion.hint)
        XCTAssertEqual(try desk.modelChat(), two.record.id)
        XCTAssertNil(desk.pendingCourseChat)
        XCTAssertEqual(desk.chat?.record.content.conversation?.origin, course.reference(block: steps[1].id))
        desk.visit(.item(first.id))
        XCTAssertEqual(desk.composer, "Unfinished question")
        desk.visit(.item(second.id))
        XCTAssertEqual(desk.activeChat, two.record.id)
        XCTAssertEqual(desk.composer, PracticeQuestion.hint)
        XCTAssertEqual(try library.read().records(.conversation).count, 1)
        XCTAssertTrue(try library.get(second.id).record.content.exercise?.attempts.isEmpty == true)
    }

    @MainActor func testPracticeAvoidsUnrelatedOrAmbiguousCourseChats() throws {
        let exercise = Exercise(prompt: "Find the area", source: paper.reference(page: 4))
        let item = try library.save(Record(title: "Unit", content: .exercise(exercise), goals: [course.id]))
        let lecture = try library.save(discussion(0).record)
        let desk = Desk()
        desk.library = library
        desk.state = try library.read()
        desk.visit(.item(lecture.id))
        desk.composer = "Lecture question"
        desk.visit(.item(item.id))
        XCTAssertNil(desk.activeChat)
        XCTAssertTrue(desk.composer.isEmpty)
        desk.excludedContext = [paper.id]
        XCTAssertThrowsError(try desk.preparePractice(item.id))
        XCTAssertNil(desk.attachment)
        desk.back()
        XCTAssertEqual(desk.activeChat, lecture.id)
        XCTAssertEqual(desk.composer, "Lecture question")
        var goal = try XCTUnwrap(course.record.content.goal)
        goal.path.append(Milestone(title: "Same page", source: paper.reference(page: 4)))
        var revised = course.record
        revised.content = .goal(goal)
        _ = try library.save(revised, base: course.revision)
        desk.state = try library.read()
        XCTAssertNil(try CourseDiscussion.practice(item, goal: course.id, in: desk.state))
        desk.visit(.item(item.id))
        XCTAssertNil(desk.activeChat)
        XCTAssertNil(desk.pendingCourseChat)
    }

    private func assign(_ list: [CourseReading]) throws {
        var updated = course.record
        updated.content.goal?.path[0].assignments = list
        course = try library.save(updated, base: course.revision)
    }

    private func discussionTurn(_ pages: ClosedRange<Int>, chat: UUID) -> Turn {
        var region = SelectionRegion(x: 0, y: 0, width: 1, height: 1)
        region.snapshot = String(repeating: "a", count: 64)
        let refs = pages.map { paper.reference(page: $0, region: region) }
        return Turn(mode: .teach, question: "Explain", answer: "Working", passage: refs[0],
                    companions: Array(refs.dropFirst()), status: .finished, chatID: chat)
    }

    func testNextPagesStopAtTheAssignedBoundaryAndNeverJumpToAnotherSection() throws {
        let saved = try library.save(discussion(0).record)
        let first = CourseReading(title: "Lines", start: paper.reference(page: 1), through: 3, stopBefore: "1.1 Exercises")
        let second = CourseReading(title: "Planes", start: paper.reference(page: 5), through: 6)
        let turn = discussionTurn(1...2, chat: saved.id)
        XCTAssertEqual(turn.nextPages(in: try library.read())?.pages, 3...4)
        try assign([first, second])
        let state = try library.read()
        XCTAssertEqual(try discussion(0).record.id, saved.id)
        let next = try XCTUnwrap(turn.nextPages(in: state))
        XCTAssertEqual(next.pages, 3...3)
        XCTAssertTrue(next.question.contains("stop before the heading “1.1 Exercises” on PDF page 3"))
        let choices = ReadingRange.choices(from: paper.reference(page: 2), in: paper, within: .section(first))
        XCTAssertEqual(choices.map(\.pages), [2...2, 2...3])
        XCTAssertNil(choices.first?.stopBefore)
        XCTAssertEqual(choices.last?.stopBefore, first.stopBefore)
        XCTAssertNil(discussionTurn(2...3, chat: saved.id).nextPages(in: state))
        XCTAssertNil(discussionTurn(4...4, chat: saved.id).nextPages(in: state))
        XCTAssertEqual(discussionTurn(5...5, chat: saved.id).nextPages(in: state)?.pages, 6...6)
        let other = try library.save(discussion(1).record)
        XCTAssertEqual(discussionTurn(1...2, chat: other.id).nextPages(in: try library.read())?.pages, 3...4)
        XCTAssertEqual(course.record.content.goal?.path[0].stage, .next)
        XCTAssertNil(course.record.content.goal?.path[0].companions)
        XCTAssertEqual(try discussion(0).reading.references, [steps[0].source!])
        XCTAssertTrue(state.previousReadings(paper.reference(page: 3)).contains {
            $0.document.record == course.id && $0.document.block == steps[0].id && $0.source.page == 3
        })
    }

    func testSelectedPagesIncludeOnlyTheMatchingSectionAndDoNotAttachAReadingList() throws {
        let lines = CourseReading(title: "Line equation", start: paper.reference(page: 1), through: 3)
        let planes = CourseReading(title: "Plane equation", start: paper.reference(page: 4), through: 6)
        try assign([lines, planes])
        let question = ContextRequest(goal: course.id, selection: paper.reference(page: 2),
                                      question: "Explain the notation", fullWorkspace: true)
        let value = try question.assemble(in: library, state: library.read())
        XCTAssertTrue(value.text.contains(lines.title))
        XCTAssertFalse(value.text.contains(planes.title))
        XCTAssertTrue(value.companions?.isEmpty ?? true)
        XCTAssertFalse(course.record.content.goal!.outline(includeReferences: true, excluding: [paper.id]).contains(lines.title))
        let index = try library.read().previousReadings(paper.ref)
        XCTAssertEqual(index.filter { $0.document.block == steps[0].id }.count, 1)
    }

    func testReviewingTheSameBookUsesTheOpenLecturesOwnAssignment() throws {
        let page = paper.reference(page: 2)
        let lecture = CourseReading(title: "First pass", start: page, through: 6)
        let review = CourseReading(title: "Exam revision", start: page, through: 3)
        var updated = course.record
        updated.content.goal?.path[0].assignments = [lecture]
        updated.content.goal?.path[1].assignments = [review]
        course = try library.save(updated, base: course.revision)
        let saved = try library.save(discussion(1).record)
        for full in [true, false] {
            let request = ContextRequest(goal: course.id, selection: page, chat: saved.id,
                                         question: "How do I apply this?", fullWorkspace: full)
            let manifest = try request.assemble(in: library, state: library.read())
            XCTAssertTrue(manifest.text.contains(review.title))
            XCTAssertFalse(manifest.text.contains(lecture.title))
        }
    }

    func testAssignmentValidationKeepsAnExactEditionAndNeverTreatsACropAsAPage() throws {
        let reading = CourseReading(title: "Plane", start: paper.reference(page: 2), through: 4)
        try assign([reading])
        XCTAssertNotNil(reading.source(in: try library.read()))
        let invalid = [CourseReading(title: " ", start: paper.reference(page: 2), through: 3),
                       CourseReading(title: "No start", start: paper.ref, through: 2),
                       CourseReading(title: "Backwards", start: paper.reference(page: 2), through: 1),
                       CourseReading(title: "Crop", start: discussionTurn(2...2, chat: UUID()).passage!, through: 2)]
        for value in invalid { XCTAssertThrowsError(try assign([value])) }
        XCTAssertThrowsError(try assign([reading, CourseReading(title: "Overlap", start: paper.reference(page: 4), through: 6)]))
        XCTAssertThrowsError(try assign([reading, reading]))
        XCTAssertNil(CourseReading(title: "Outside", start: paper.reference(page: 5), through: 7).source(in: try library.read()))
        var changed = paper.record
        changed.title = "Another edition"
        _ = try library.save(changed, base: paper.revision)
        XCTAssertNil(reading.source(in: try library.read()))
        XCTAssertEqual(try discussion(0).step.assignments, [reading])
    }

    func testAssignedReadingFindsTheFirstGapWithoutCountingDraftsOrSelections() throws {
        let reading = CourseReading(title: "Lines", start: paper.reference(page: 1), through: 6)
        let chat = try discussion(0).record.id
        var selected = discussionTurn(3...3, chat: chat)
        selected.passage?.region?.height = 0.4
        var draft = discussionTurn(3...6, chat: chat)
        draft.answer = ""
        var failed = discussionTurn(3...4, chat: chat)
        failed.status = .failed
        let early = discussionTurn(1...2, chat: chat)
        let late = discussionTurn(5...6, chat: chat)
        let turns = [early, selected, draft, failed, late, early]
        let state = try library.read()
        let gap = try XCTUnwrap(reading.part(after: turns, in: state))
        XCTAssertEqual(gap.range?.pages, 3...4)
        XCTAssertEqual(gap.discussed, 4)
        let review = try XCTUnwrap(reading.part(after: turns + [discussionTurn(3...4, chat: chat)], in: state))
        XCTAssertEqual(review.range?.pages, 1...4)
        XCTAssertEqual(review.discussed, 6)
        XCTAssertTrue(review.review)
    }

    func testRequiresCurrentCourseStep() throws {
        let ordinary = try library.save(Record(title: "Study", content: .goal(Goal(path: steps))))
        XCTAssertThrowsError(try CourseDiscussion(goal: ordinary.id, step: steps[0].id, in: library.read()))
        XCTAssertThrowsError(try CourseDiscussion(goal: course.id, step: UUID(), in: library.read()))
        var state = try library.read()
        state.waiting[course.id] = ["Waiting"]
        XCTAssertThrowsError(try CourseDiscussion(goal: course.id, step: steps[0].id, in: state))
    }

    @MainActor func testSwitchingLecturesRestoresDraftAndNeverSendsOrClobbersAnotherChat() throws {
        let desk = Desk()
        desk.library = library
        desk.state = try library.read()
        desk.visit(.item(course.id))
        desk.newChat()
        let unrelated = try XCTUnwrap(desk.chat)
        desk.composer = "Keep this"
        desk.openCourseChat(course.id, step: steps[0].id)
        let first = try XCTUnwrap(desk.chat)
        XCTAssertNotEqual(first.id, unrelated.id)
        XCTAssertEqual(desk.attachment, steps[0].source)
        XCTAssertEqual(desk.mode, .teach)
        XCTAssertTrue(desk.composer.contains(steps[0].title))
        desk.composer = "What about parallel lines?"
        desk.openCourseChat(course.id, step: steps[1].id)
        XCTAssertNotEqual(desk.chat?.id, first.id)
        XCTAssertEqual(desk.attachment, steps[1].source)
        desk.openCourseChat(course.id, step: steps[0].id)
        XCTAssertEqual(desk.activeChat, first.id)
        XCTAssertEqual(desk.composer, "What about parallel lines?")
        desk.openCourseChat(course.id, step: steps[0].id)
        XCTAssertEqual(desk.composer, "What about parallel lines?")
        desk.chooseChat(unrelated, expanded: true)
        XCTAssertEqual(desk.composer, "Keep this")
        let chats = try library.read().records(.conversation)
        XCTAssertEqual(chats.count, 3)
        XCTAssertTrue(chats.allSatisfy { $0.record.content.conversation?.turns.isEmpty == true })
        XCTAssertTrue(desk.activity.isEmpty)
    }
}
