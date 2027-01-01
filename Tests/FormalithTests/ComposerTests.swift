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

    @MainActor func testTabInsertsOnlyTheVisibleSuffixAtTheEndAndNeverSends() throws {
        let view = MessageTextView()
        var sends = 0
        view.send = { sends += 1 }
        view.string = "Why"
        view.setSelectedRange(NSRange(location: 3, length: 0))
        view.completion = { $0 == "Why" ? " does Lemma 6.1 apply?" : nil }
        let tab = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48))
        view.keyDown(with: tab)
        XCTAssertEqual(view.string, "Why does Lemma 6.1 apply?")
        view.setSelectedRange(NSRange(location: 0, length: 3))
        view.completion = { _ in "SHOULD NOT APPEAR" }
        view.keyDown(with: tab)
        XCTAssertFalse(view.string.contains("SHOULD NOT APPEAR"))
        XCTAssertEqual(sends, 0)
    }

    @MainActor func testTwoTiersUseTheCurrentReplyAndPreserveAnUnsentDraft() throws {
        let ref = Reference(record: UUID(), revision: "one")
        var turn = Turn(mode: .teach, question: "How?", answer: "Use Lemma 6.1.", status: .finished,
                        inlineLinks: [InlineLink(text: "Lemma 6.1", label: "Counting", targets: [ref])])
        let choices = try XCTUnwrap(turn.nextQuestions)
        XCTAssertEqual(Set(choices.directions).count, 3)
        XCTAssertTrue(choices.directions.allSatisfy { $0.contains("Lemma 6.1") })
        XCTAssertFalse(choices.directions.contains(choices.draft))
        let model = ReplySuggestions(directions: ["Count the panels?", "Try a four-line example?", "What changes over F5?"],
                                     draft: "Explain the panel count without counting a chamber twice.", title: "Panel count")
        turn.suggestions = model
        let chat = Saved(record: Record(title: "A question", content: .conversation(Dialogue(turns: [turn]))),
                         revision: "chat", date: .now, author: "You")
        let desk = Desk()
        desk.state.current[chat.id] = chat
        desk.activeChat = chat.id
        let request = ContextRequest(chat: chat.id)
        let guide = ComposerGuide(workspace: workspace, state: desk.state, request: request, mode: .teach)
        XCTAssertEqual(guide.local.suffix, model.draft)
        XCTAssertEqual(turn.nextQuestions?.directions, model.directions)
        desk.composer = "My calculation"
        desk.prepareDirection(model.directions[1], from: turn)
        XCTAssertEqual(desk.composer, "My calculation\nTry a four-line example?")
        XCTAssertTrue(desk.jobs.isEmpty)
        desk.excludedContext.insert(ref.record)
        desk.prepareDirection(model.directions[0], from: turn)
        XCTAssertEqual(desk.composer, "My calculation\nTry a four-line example?")
        turn.mode = .hint
        XCTAssertNotEqual(turn.nextQuestions?.draft, model.draft)
        turn.status = .failed
        XCTAssertNil(turn.nextQuestions)
    }

    @MainActor func testJumpInAChatUsesTheChosenReplyWithoutReplacingAnUnsentDraft() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let lib = try Library(dir.appendingPathComponent("study"), create: true)
        let early = Turn(mode: .teach, question: "Explain the first example.", answer: "Use Lemma 6.1.", status: .finished)
        let latest = Turn(mode: .teach, question: "Explain a different example.", answer: "Use Lemma 9.4.", status: .finished)
        let chat = try lib.save(Record(title: "Lecture", content: .conversation(Dialogue(turns: [early, latest]))))
        let desk = Desk()
        desk.state = try lib.read()
        desk.activeChat = chat.id
        desk.composer = "My unfinished question"
        XCTAssertNil(desk.focusReply(early.id))
        XCTAssertNil(desk.attachment)
        XCTAssertEqual(desk.composer, "My unfinished question")
        desk.composer = ""
        let ref = try XCTUnwrap(desk.focusReply(early.id))
        XCTAssertEqual(ref, chat.reference(block: early.id))
        let request = desk.nextContext
        let context = try request.assemble(in: lib, state: desk.state)
        XCTAssertEqual(context.selectedReply, true)
        XCTAssertEqual(context.selection?.block, early.id)
        XCTAssertTrue(context.selection?.quote.contains("Lemma 6.1") == true)
        XCTAssertFalse(context.selection?.quote.contains("Lemma 9.4") == true)
        let guide = ComposerGuide(workspace: lib.id, state: desk.state, request: request, mode: .teach)
        XCTAssertEqual(guide.local.suffix, early.nextQuestions?.draft)
        XCTAssertNotEqual(guide.local.suffix, latest.nextQuestions?.draft)
        let saved = try XCTUnwrap(desk.chat?.record.content.conversation?.turns.first)
        desk.prepareDirection(try XCTUnwrap(saved.nextQuestions?.directions.first), from: saved)
        XCTAssertEqual(desk.composer, early.nextQuestions?.directions.first)
        XCTAssertEqual(desk.attachment, ref)
        XCTAssertTrue(desk.jobs.isEmpty)
        desk.composer = ""
        desk.attachment = nil
        desk.excludedContext.insert(chat.id)
        XCTAssertNil(desk.focusReply(early.id))
        XCTAssertNil(desk.attachment)
    }

    @MainActor func testSavedQuestionStaysOutOfHistoryUntilSelectedAndNeverAutoSends() throws {
        let ref = Reference(record: UUID(), revision: "ink")
        let turn = Turn(mode: .teach, question: "Use my drawing", status: .finished, sketch: ref)
        let chat = Saved(record: Record(title: "Tomorrow", content: .conversation(Dialogue(turns: [turn]))),
                         revision: "draft", date: .now, author: "You")
        var index = CitationIndex()
        let manifest = ContextManifest(workspace: workspace, goal: nil)
        XCTAssertTrue(manifest.discussion(chat, index: &index).isEmpty)
        let desk = Desk()
        desk.state.current[chat.id] = chat
        desk.activeChat = chat.id
        desk.excludedContext.insert(ref.record)
        desk.prepareQuestion(turn)
        XCTAssertTrue(desk.composer.isEmpty)
        desk.excludedContext.removeAll()
        desk.prepareQuestion(turn)
        XCTAssertEqual(desk.mode, .teach)
        XCTAssertEqual(desk.composer, turn.question)
        XCTAssertEqual(desk.sketch, ref)
        XCTAssertTrue(desk.jobs.isEmpty)
    }

    @MainActor func testResumeQuestionPreservesSelectionAcrossChatSwitchesAndChecksForStaleText() throws {
        let chatID = UUID()
        let ref = Reference(record: UUID(), revision: "page")
        let saved = Turn(mode: .teach, question: "Which action?", passage: ref, status: .finished,
                         chatID: chatID, submittedExcerpt: "The group acts transitively.")
        let chat = Saved(record: Record(id: chatID, title: "A", content: .conversation(Dialogue(turns: [saved]))),
                         revision: "chat", date: .now, author: "You")
        let desk = Desk(isolated: true)
        desk.state.current[chat.id] = chat
        desk.activeChat = chat.id
        desk.composer = "Different draft"
        desk.prepareQuestion(saved)
        XCTAssertNil(desk.preparedQuestion)
        XCTAssertEqual(desk.composer, "Different draft")
        desk.composer = ""
        desk.prepareQuestion(saved)
        desk.switchChat(nil, in: nil)
        XCTAssertNil(desk.preparedQuestion)
        desk.switchChat(chat.id, in: nil)
        XCTAssertEqual(desk.attachment, ref)
        XCTAssertEqual(desk.preparedQuestion?.submittedExcerpt, saved.submittedExcerpt)
        var request = Question(chat: chat.id, text: desk.composer, mode: desk.mode, selection: desk.attachment, options: AgentOptions())
        let original = try request.resuming(desk.preparedQuestion, in: chat)
        XCTAssertEqual(original.id, saved.id)
        XCTAssertEqual(original.draft, chat.reference(block: saved.id))
        request.text += " Give an example."
        let edited = try request.resuming(saved, in: chat)
        XCTAssertNotEqual(edited.id, saved.id)
        XCTAssertEqual(edited.draft, original.draft)
        var changed = saved
        changed.submittedExcerpt = "Changed on phone"
        XCTAssertThrowsError(try request.resuming(changed, in: chat))
        request.selection = nil
        XCTAssertNil(try request.resuming(saved, in: chat).draft)
        desk.composer = ""
        XCTAssertNil(desk.preparedQuestion)
    }

    func testLocalDirectionsSeparateReasoningAssumptionsAndPractice() throws {
        for body in [#"$a=b$"#, "$$\na=b\n$$", #"\(a=b\)"#, "\\[\na=b\n\\]"] {
            let turn = Turn(mode: .teach, question: "Why?", answer: "`$code=12345$`\n```swift\n$x=1000$\n```\n" + body, status: .finished)
            let choices = try XCTUnwrap(turn.nextQuestions)
            XCTAssertTrue(choices.directions[0].contains("$a=b$"), choices.directions[0])
            XCTAssertEqual(choices.directions.filter { $0.contains("$") }.count, 1)
            XCTAssertTrue(choices.directions[1].contains("assumption"))
            XCTAssertTrue(choices.directions[2].contains("exercise"))
            XCTAssertFalse(choices.directions.contains(choices.draft))
        }
    }

    func testAFormulaInAHintGivesASpecificFollowUpWithoutAskingForTheSolution() throws {
        let turn = Turn(mode: .hint, question: "Give one hint.", answer: "Try setting $u=1-x$.", status: .finished)
        let choices = try XCTUnwrap(turn.nextQuestions)
        XCTAssertEqual(Set(choices.directions).count, 3)
        XCTAssertTrue(choices.directions.first?.contains("$u=1-x$") == true)
        XCTAssertTrue(choices.draft.contains("$u=1-x$"))
        XCTAssertFalse(choices.directions.contains(choices.draft))
    }

    func testLegacyRepliesProposeTheTopicWithoutRepeatingAnEntireQuestion() throws {
        let turn = Turn(mode: .discuss, question: "Why do we use left cosets here?",
                        answer: "The fiber is the left coset of the stabilizer.", status: .finished)
        let suggestions = try XCTUnwrap(turn.nextQuestions)
        XCTAssertEqual(suggestions.directions.count, 3)
        for suggestion in suggestions.directions + [suggestions.draft] {
            XCTAssertTrue(suggestion.contains("left cosets"), suggestion)
            XCTAssertFalse(suggestion.contains("here?"), suggestion)
        }
    }

    func testStudyPromptsUseNumberAndMethodInsteadOfGenericHeadings() throws {
        let turn = Turn(mode: .teach, question: "Tutorial, problem 4. Work from the problem.",
                        answer: """
                        ## Problem 4 [[R1]]
                        **The rank–nullity theorem.** Compute the kernel.
                        ## Final answers — Problem 4
                        $$x=2$$
                        """, status: .finished)
        let prompts = try XCTUnwrap(turn.nextQuestions)
        XCTAssertTrue(prompts.valid)
        XCTAssertTrue(prompts.directions[0].contains("problem 4"))
        XCTAssertTrue(prompts.directions[1].contains("rank–nullity theorem"), prompts.directions[1])
        XCTAssertTrue(prompts.directions[2].contains("problem 4"))
        XCTAssertTrue(prompts.draft.contains("problem 4"))
        XCTAssertFalse(prompts.directions.joined().contains("Final answers"))
        XCTAssertFalse(prompts.directions.joined().contains("this step"))
        XCTAssertFalse(prompts.directions.joined().contains("[["))
    }

    func testFeedbackUsesAPrintedTopicAndDoesNotAssumeALearnerError() throws {
        let page = Reference(record: UUID(), revision: "one", page: 9)
        let turn = Turn(mode: .discuss, question: "Go through the examiner’s feedback.",
                        answer: "## Orthogonal projections [[R1:p9]]\nExplain the example.\n## Five principles to remember\nAnd a summary.",
                        passage: page, status: .finished)
        let prompts = try XCTUnwrap(turn.nextQuestions)
        XCTAssertTrue(prompts.valid)
        XCTAssertTrue(prompts.directions.joined().contains("Orthogonal projections"))
        XCTAssertTrue(prompts.directions.joined().contains("page 9"))
        XCTAssertFalse(prompts.directions.joined().contains("principles"))
        XCTAssertFalse(prompts.directions.joined().contains("my mistake"))
        XCTAssertFalse(prompts.directions.contains(prompts.draft))
    }

    func testBlankPagesAndProblemLabelsDoNotTurnIntoTheorems() throws {
        let page = Reference(record: UUID(), revision: "v", page: 3)
        var turn = Turn(mode: .discuss, question: "Check the examiner's annotations.",
                        answer: "The blank page contains no printed question.", passage: page, status: .finished)
        XCTAssertTrue(try XCTUnwrap(turn.nextQuestions).draft.contains("Skip PDF page 3"))
        turn.question = "Show me problem 8."
        turn.answer = "## (b)(i)\nStep by step\n### Step 1: Choose the method\nUse the two triangles."
        turn.inlineLinks = [InlineLink(text: "Problem 8", label: "Problem 8", targets: [page])]
        let next = try XCTUnwrap(turn.nextQuestions)
        XCTAssertFalse(next.directions.joined().contains("conditions for Problem"))
        XCTAssertFalse(next.directions.joined().contains("use “Problem"))
        XCTAssertFalse(next.directions.joined().contains("(b)(i)"))
        XCTAssertFalse(next.directions.joined().contains("Choose the method"))
        turn.answer = "**Triangle inequality.** Compare the side lengths."
        XCTAssertTrue(turn.nextQuestions?.directions[1].contains("Triangle inequality") == true)
    }

    func testPageDirectionsUseReadableMathAndRetainTheExactSource() throws {
        let page = Reference(record: UUID(), revision: "one", page: 5)
        var turn = Turn(mode: .teach, question: "Explain these pages.",
                        answer: #"## PDF page 5 — A worked example [[R2]]"# + "\n" + #"$\overrightarrow{AB}=\frac{1}{2}\overrightarrow{CD}$"#,
                        passage: page, status: .finished)
        let original = turn.answer
        let choices = try XCTUnwrap(turn.nextQuestions)
        XCTAssertTrue(choices.valid)
        XCTAssertFalse(choices.directions.joined().contains("\\overrightarrow"))
        XCTAssertTrue(choices.directions.joined().contains("page 5"))
        XCTAssertEqual(turn.answer, original)
        turn.answer = "## 4(a)\n**Local coordinates.** Write $x=r\\cos\\theta, y=r\\sin\\theta$."
        let clear = try XCTUnwrap(turn.nextQuestions)
        XCTAssertTrue(clear.directions.first?.contains("\\cos") == true, clear.directions[0])
        XCTAssertTrue(clear.directions.allSatisfy { !MathLabel.plain($0).contains("\\") })
        XCTAssertFalse(clear.directions.joined().contains("“4(a)”"))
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
