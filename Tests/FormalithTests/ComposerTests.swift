import AppKit
import XCTest
@testable import Formalith

final class ComposerTests: XCTestCase {
    private let workspace = UUID()

    @MainActor func testComposerKeepsOneLineUntilWritingNeedsMoreRoom() {
        for size: CGFloat in [13, 18] {
            let empty = MessageEditor.height(for: "", width: 285, fontSize: size)
            let short = MessageEditor.height(for: "Explain this", width: 285, fontSize: size)
            let two = MessageEditor.height(for: "First\nSecond", width: 285, fontSize: size)
            let long = String(repeating: "Compare the two examples. ", count: 20)
            XCTAssertEqual(short, empty)
            XCTAssertLessThan(empty, size * 2 + 9)
            XCTAssertGreaterThan(two, short)
            XCTAssertGreaterThan(MessageEditor.height(for: long, width: 285, fontSize: size),
                                 MessageEditor.height(for: long, width: 900, fontSize: size))
            XCTAssertEqual(MessageEditor.height(for: long, width: 100, fontSize: size), 186)
        }
    }

    func testHintsNeverLeaveDeviceOrSuggestAnswers() throws {
        for text in ["Hint only. Remind me what to fix", "Don’t solve this", "Give me a nudge", "No spoilers, please", "Without the solution"] {
            let input = ContextRequest(question: text, fullWorkspace: true)
            let guide = ComposerGuide(workspace: workspace, state: LibraryState(), request: input, mode: .teach)
            XCTAssertEqual(guide.local.next.map(\.action), [.hint])
            XCTAssertTrue(guide.targets.isEmpty)
            XCTAssertFalse(guide.canRefine)
            XCTAssertThrowsError(try guide.response(options: AgentOptions()))
            XCTAssertNil(guide.accept(#"{"suffix":" the endpoints","action":"hint","target":""}"#, origin: "model"))
        }
    }

    func testDeterministicCompletionAndInvalidActions() throws {
        var request = ContextRequest(question: "Teach this and formalize it in")
        let guide = ComposerGuide(workspace: workspace, state: LibraryState(), request: request, mode: .example)
        XCTAssertEqual(guide.local.next.first?.action, .formalize)
        XCTAssertTrue(guide.combined)
        XCTAssertEqual(guide.local.suffix, " Lean.")
        XCTAssertFalse(guide.canRefine)
        request.question = "Why do these four lines"
        let unfinished = ComposerGuide(workspace: workspace, state: LibraryState(), request: request, mode: .discuss)
        XCTAssertTrue(unfinished.canRefine)
        for bad in ["Delete this note", "0", "-1", "9999", "1. Open a chat", "2 3"] {
            XCTAssertNil(unfinished.accept(bad, origin: "model"))
        }
        let good = try XCTUnwrap(unfinished.accept("1", origin: "model"))
        XCTAssertEqual(good.next.first?.action, .teach)
        XCTAssertEqual(good.suffix, " " + unfinished.choices[0])
    }

    func testScopedContextAndExcludedCrossChatMaterial() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = try Library(dir.appendingPathComponent("study"), create: true)
        let other = try lib.save(Record(title: "Flag counts", content: .goal(Goal())))
        let block = Block(role: .theorem, text: "A stabilizer relation.")
        let statement = try lib.save(Record(title: "Stabilizer theorem", content: .note(Note(blocks: [block])), goals: [other.id]))
        let turn = Turn(mode: .teach, question: "Which stabilizer?", passage: statement.reference(block: block.id), status: .finished)
        let chat = try lib.save(Record(title: "Stabilizer", content: .conversation(Dialogue(turns: [turn])), goals: [other.id]))
        let state = try lib.read()
        var request = ContextRequest(goal: UUID(), question: "Explore the stabilizer")
        func guide() -> ComposerGuide { ComposerGuide(workspace: lib.id, state: state, request: request, mode: .teach) }
        XCTAssertTrue(guide().targets.isEmpty)
        request.fullWorkspace = true
        XCTAssertEqual(Set(guide().targets.map { $0.reference.record }), [statement.id, chat.id])
        request.selection = statement.reference(block: block.id)
        XCTAssertEqual(guide().local.next.first?.target, request.selection)
        request.excluded = [statement.id]
        XCTAssertTrue(guide().targets.isEmpty)
        XCTAssertFalse(String(decoding: try Codec.encode(guide().response(options: AgentOptions()).request), as: UTF8.self).contains("stabilizer relation"))
        request.excluded = []
        request.question = ""
        request.chat = chat.id
        request.selection = nil
        XCTAssertEqual(guide().local.next.first?.action, .resume)
    }

    @MainActor func testBranchAndBackKeepOriginalDraftAndRespectExclusions() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = try Library(dir.appendingPathComponent("study"), create: true)
        let goal = try lib.save(Record(title: "Study", content: .goal(Goal())))
        let parent = try lib.save(Record(title: "Question", content: .conversation(Dialogue()), goals: [goal.id]))
        let target = try lib.save(Record(title: "Lemma", content: .note(Note()), goals: [goal.id]))
        let desk = Desk()
        desk.library = lib
        desk.state = try lib.read()
        desk.location = Location(screen: .item(goal.id), goal: goal.id)
        desk.activeChat = parent.id
        desk.composer = "Keep this unsent text"
        let blocked = UUID()
        desk.excludedContext = [blocked]
        desk.access = .scoped
        desk.explore(target.ref, question: "New discussion")
        let branch = try XCTUnwrap(desk.chat)
        XCTAssertNotEqual(branch.id, parent.id)
        XCTAssertEqual(branch.record.content.conversation?.origin, target.ref)
        XCTAssertEqual(desk.composer, "New discussion")
        XCTAssertEqual(desk.access, .scoped)
        XCTAssertEqual(desk.excludedContext, [blocked])
        desk.back()
        XCTAssertEqual(desk.activeChat, parent.id)
        XCTAssertEqual(desk.composer, "Keep this unsent text")
        XCTAssertEqual(desk.excludedContext, [blocked])
        desk.forward()
        XCTAssertEqual(desk.activeChat, branch.id)
        XCTAssertEqual(desk.composer, "New discussion")
        XCTAssertEqual(desk.attachment, target.ref)
    }

    @MainActor func testSelectingAndAskingAreSeparateAndRespectDestinationDraft() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = try Library(dir, create: true)
        let original = try lib.save(Record(title: "Question", content: .conversation(Dialogue())))
        let target = try lib.save(Record(title: "Exploration", content: .conversation(Dialogue())))
        let note = try lib.save(Record(title: "Lemma", content: .note(Note(blocks: [Block(text: "The middle flag")]))))
        let desk = Desk()
        desk.library = lib
        desk.state = try lib.read()
        desk.activeChat = target.id
        desk.composer = "Draft"
        desk.excludedContext = [note.id]
        desk.switchChat(original.id, in: nil)
        desk.composer = "Keep this"
        desk.access = .scoped
        let ref = note.reference(block: note.record.content.note!.blocks[0].id, quote: "middle flag")
        desk.selectPassage(ref, action: nil)
        XCTAssertEqual(desk.highlight, ref)
        XCTAssertNil(desk.attachment)
        XCTAssertNil(desk.clip)
        XCTAssertEqual(desk.composer, "Keep this")
        XCTAssertEqual(desk.activeChat, original.id)
        desk.selectPassage(ref, action: .why)
        XCTAssertEqual(desk.passagePrompt?.reference, ref)
        XCTAssertThrowsError(try desk.preparePassage(ref, text: "Why?", mode: .teach, in: target))
        XCTAssertNil(desk.attachment)
        XCTAssertEqual(desk.activeChat, original.id)
        desk.switchChat(target.id, in: nil)
        desk.excludedContext = []
        desk.switchChat(original.id, in: nil)
        try desk.preparePassage(ref, text: "Why?", mode: .teach, in: target)
        XCTAssertEqual(desk.composer, "Draft\nWhy?")
        XCTAssertEqual(desk.access, .scoped)
        XCTAssertEqual(desk.attachment, ref)
        XCTAssertEqual(try lib.read().current.count, 3)
        desk.switchChat(original.id, in: nil)
        XCTAssertEqual(desk.composer, "Keep this")
    }

    func testOpenAtAQuestionThenFollowAfterScrollingToTheEnd() {
        let id = UUID()
        var view = ChatPosition.opening(nil, latest: id)
        XCTAssertTrue(ChatPosition.opening(ChatPosition(), latest: id).following)
        XCTAssertTrue(ChatPosition.opening(nil, latest: nil).following)
        XCTAssertFalse(view.following)
        view.moved(to: 0, range: 0)
        XCTAssertEqual(view.turn, id)
        view.moved(to: 37, range: 90)
        XCTAssertNil(view.turn)
        XCTAssertEqual(view.offset, 37)
        view.moved(to: 90, range: 90)
        XCTAssertTrue(ChatPosition.opening(view, latest: id).following)
    }

    func testReadingAwayPausesFollowAndManualPauseSurvivesAtTail() {
        var view = ChatPosition()
        view.moved(to: 80, range: 100)
        XCTAssertFalse(view.following)
        view.moved(to: 98, range: 100)
        XCTAssertTrue(view.following)
        view.paused = true
        view.moved(to: 100, range: 100)
        XCTAssertFalse(view.following)
    }

    func testAutomaticRequestsHaveCooldown() {
        var cadence = PredictionCadence()
        let now = ContinuousClock.now
        XCTAssertTrue(cadence.start(at: now))
        XCTAssertFalse(cadence.start(at: now + .seconds(19)))
        XCTAssertTrue(cadence.start(at: now + .seconds(20)))
    }

    @MainActor func testSendKeysRespectComposition() {
        XCTAssertTrue(MessageTextView.sendsReturn(code: 36, modifiers: [], marked: false))
        XCTAssertTrue(MessageTextView.sendsReturn(code: 76, modifiers: .command, marked: false))
        XCTAssertFalse(MessageTextView.sendsReturn(code: 36, modifiers: .shift, marked: false))
        XCTAssertFalse(MessageTextView.sendsReturn(code: 36, modifiers: .command, marked: true))
        XCTAssertFalse(MessageTextView.sendsReturn(code: 36, modifiers: [], marked: true))
    }
}
