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
