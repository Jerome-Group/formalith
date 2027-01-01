import Foundation
import XCTest
@testable import Providers
@testable import Formalith

final class WorkspaceAgentTests: XCTestCase {
    private var folder: URL!
    private var library: Library!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        library = try Library(folder, create: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func toolset(_ request: ContextRequest = ContextRequest(), review: Bool = false) throws -> WorkspaceTools {
        let manifest = try request.assemble(in: library, state: library.read())
        return WorkspaceTools(library: library, task: UUID(), context: manifest, mode: .example,
                              options: AgentOptions(access: .full, reviewChanges: review),
                              hooks: AgentHooks(approve: { _ in true }, settings: { AgentOptions() }))
    }

    private func call(_ tools: WorkspaceTools, _ name: String, _ fields: [String: String]) async throws -> ProviderToolResult {
        try await tools.handle(.init(requestID: tools.task, id: UUID().uuidString, name: name,
                                     arguments: .object(fields.mapValues(ProviderJSON.string))))
    }

    func testGroupedChecksShareOneResultAndFailedBatchStaysFailed() async throws {
        guard ProcessInfo.processInfo.environment["FORMALITH_TEST_PYTHON"] != nil else {
            throw XCTSkip("Configure the Mac SymPy engine.")
        }
        let tools = try toolset()
        let expression = "[sqrt(3^2 + 4^2), integrate(x, (x, 0, 1))]"
        let response = try await call(tools, "calculate", ["expression": expression])
        XCTAssertTrue(response.success, response.text)
        XCTAssertTrue(response.text.contains("[5, 1/2]"), response.text)
        XCTAssertTrue(response.text.hasPrefix("[[T1]]"))
        let records = try library.read().records(.result)
        XCTAssertEqual(records.count, 1)
        let saved = try XCTUnwrap(records.first)
        guard case .result(let calculation) = saved.record.content else { return XCTFail() }
        XCTAssertEqual(calculation.source, expression)
        XCTAssertEqual(calculation.state, .completed)
        XCTAssertEqual(calculation.output, "[5, 1/2]")
        let receipts = await tools.receipts
        XCTAssertEqual(receipts.map(\.saved.record), [saved.id])
        let citations = await tools.citations
        XCTAssertEqual(try citations.exact("[[T1]]").revision, saved.revision)

        let failed = try await call(tools, "calculate", ["expression": "[3+4, missing_function(1)]"])
        XCTAssertFalse(failed.success, failed.text)
        XCTAssertTrue(failed.text.hasPrefix("[[T2]]"), failed.text)
        let updated = await tools.citations
        let failure = try library.dereference(updated.exact("[[T2]]"))
        guard case .result(let attempt) = failure.record.content else { return XCTFail() }
        XCTAssertEqual(attempt.state, .failed)
        XCTAssertTrue(attempt.output.isEmpty)
        XCTAssertEqual(try updated.exact("[[T1]]").revision, saved.revision)
    }

    private func manager(_ chat: Saved, excluded: Set<UUID> = [], review: Bool = false, preferences: StudyPreferences? = nil,
                         approve: @escaping @Sendable (Addition) async -> Bool = { _ in false }) throws -> WorkspaceTools {
        let options = AgentOptions(access: .full, reviewChanges: review)
        let request = ContextRequest(chat: chat.id, excluded: excluded, fullWorkspace: true)
        let manifest = try request.assemble(in: library, state: library.read())
        let question = Question(chat: chat.id, text: "Organize my subjects and change my reading preferences", mode: .discuss,
                                options: options, workspaceChat: true)
        return WorkspaceTools(library: library, task: question.id, context: manifest, mode: .discuss, options: options,
                              hooks: AgentHooks(approve: approve, preferences: preferences, settings: { AgentOptions() }), question: question)
    }

    func testWorkspaceToolsFileOnlyCurrentVisibleRecordsAndKeepLongTitles() async throws {
        let chat = try library.save(Record(title: "Workspace chat", content: .conversation(Dialogue(workspace: true))))
        let ordinary = try library.save(Record(title: "Regular chat", content: .conversation(Dialogue())))
        let note = try library.save(Record(title: "Which line does this matrix fix?", content: .note(Note(blocks: [Block(text: "Unchanged")]))))
        let hidden = try library.save(Record(title: "Excluded", content: .subject(Subject())))
        let ordinaryTool = try await call(manager(ordinary), "workspace_index", [:])
        XCTAssertFalse(ordinaryTool.success)
        let tools = try manager(chat, excluded: [hidden.id])
        let page = try await call(tools, "workspace_index", [:])
        XCTAssertTrue(page.text.contains(note.revision), page.text)
        XCTAssertFalse(page.text.contains(hidden.title))
        XCTAssertFalse(page.text.contains(hidden.id.uuidString))
        XCTAssertFalse(page.text.contains("Unchanged"))
        let subject = try await call(tools, "create_subject", ["title": "Algebra"])
        XCTAssertTrue(subject.success, subject.text)
        let algebra = try XCTUnwrap(library.read().records(.subject).first { $0.title == "Algebra" })
        let create = try await call(tools, "create_subject", ["title": "Group actions", "parent": algebra.id.uuidString])
        XCTAssertTrue(create.success, create.text)
        let subfield = try XCTUnwrap(library.read().records(.subject).first { $0.record.content.subject?.parent == algebra.id })
        let loop = try await call(tools, "curate_record", ["record": algebra.id.uuidString, "revision": algebra.revision,
                                                           "action": "parent", "value": subfield.id.uuidString])
        XCTAssertFalse(loop.success)
        var fields = ["record": note.id.uuidString, "revision": note.revision, "action": "add-subject", "value": hidden.id.uuidString]
        let blocked = try await call(tools, "curate_record", fields)
        XCTAssertFalse(blocked.success)
        fields["value"] = subfield.id.uuidString
        let filed = try await call(tools, "curate_record", fields)
        XCTAssertTrue(filed.success, filed.text)
        let saved = try library.get(note.id)
        XCTAssertEqual(saved.record.subjects, [subfield.id])
        fields["action"] = "label"
        fields["value"] = "Fixed lines"
        let stale = try await call(tools, "curate_record", fields)
        XCTAssertFalse(stale.success)
        fields["revision"] = saved.revision
        let proposed = try await call(manager(chat, review: true), "curate_record", fields)
        XCTAssertTrue(proposed.success, proposed.text)
        XCTAssertNil(try library.get(note.id).record.shortTitle)
        let proposal = try XCTUnwrap(library.read().proposals.first)
        try library.review(proposal, accept: true)
        let changed = try library.get(note.id)
        XCTAssertEqual(changed.record.shortTitle, "Fixed lines")
        XCTAssertEqual(changed.title, note.title)
        XCTAssertEqual(changed.record.content, note.record.content)
    }

    @MainActor func testAppSettingsAreAllowlistedReviewedAndComparedAtApplyTime() async throws {
        let suite = "Formalith.test." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = StudyPreferences(defaults: defaults)
        let chat = try library.save(Record(title: "Workspace chat", content: .conversation(Dialogue(workspace: true))))
        let fields = ["key": "agent.font", "value": "19"]
        let declined = try await call(manager(chat, preferences: prefs), "change_setting", fields)
        XCTAssertFalse(declined.success)
        XCTAssertNil(defaults.object(forKey: "agent.font"))
        XCTAssertEqual(prefs.value(.interface), "12")
        XCTAssertEqual(prefs.value(.conversation), "13")
        XCTAssertEqual(prefs.value(.editor), "13")
        XCTAssertEqual(prefs.value(.note), "14")
        let accepted = try manager(chat, preferences: prefs, approve: { addition in
            addition.grant.path.contains("13 → 19") && addition.title.contains("All workspaces")
        })
        let catalog = try await call(accepted, "setting_catalog", [:])
        XCTAssertTrue(catalog.text.contains("agent.font"))
        XCTAssertTrue(catalog.text.contains(StudyPreference.autoBuild.rawValue))
        XCTAssertEqual(prefs.value(.autoBuild), "true")
        XCTAssertFalse(catalog.text.contains("agent.access"))
        for bad in [["key": "agent.access", "value": "full"], ["key": "agent.font", "value": "80"]] {
            let result = try await call(accepted, "change_setting", bad)
            XCTAssertFalse(result.success)
        }
        let result = try await call(accepted, "change_setting", fields)
        XCTAssertTrue(result.success, result.text)
        XCTAssertEqual(defaults.double(forKey: "agent.font"), 19)
        XCTAssertThrowsError(try prefs.apply(.conversation, from: "13", to: "18"))
        let racing = try manager(chat, preferences: prefs, approve: { _ in
            try? await prefs.apply(.conversation, from: "19", to: "14")
            return true
        })
        let outdated = try await call(racing, "change_setting", ["key": "agent.font", "value": "20"])
        XCTAssertFalse(outdated.success)
        XCTAssertEqual(defaults.double(forKey: "agent.font"), 14)
        XCTAssertNil(defaults.object(forKey: "agent.access"))
    }

    @MainActor func testGlobalMathProfileAndDirectionsRequireSeparateReviewedChanges() async throws {
        let suite = "Formalith.preferences." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = StudyPreferences(defaults: defaults)
        let chat = try library.save(Record(title: "Workspace chat", content: .conversation(Dialogue(workspace: true))))
        XCTAssertEqual(prefs.value(.profile), "Balanced")
        XCTAssertEqual(prefs.value(.refine), "false")
        let request = ["key": "agent.profile", "value": "Deep"]
        let decline = try await call(manager(chat, preferences: prefs), "change_setting", request)
        XCTAssertFalse(decline.success)
        XCTAssertEqual(prefs.value(.profile), "Balanced")
        let accept = try manager(chat, preferences: prefs, approve: { $0.grant.path.contains("Balanced → Deep") })
        let catalog = try await call(accept, "setting_catalog", [:])
        XCTAssertTrue(catalog.text.contains("agent.profile"))
        let result = try await call(accept, "change_setting", request)
        XCTAssertTrue(result.success, result.text)
        XCTAssertEqual(MathProfile.read(defaults), .deep)
        let refine = try await call(accept, "change_setting", ["key": "learning.refine", "value": "true"])
        XCTAssertFalse(refine.success)
        XCTAssertEqual(prefs.value(.refine), "false")
        XCTAssertThrowsError(try prefs.apply(.profile, from: "Deep", to: "Some other model"))
    }

    @MainActor func testLinkedOutlinesStayInOneWorkspaceChatAndNeverImportForeignContent() throws {
        let other = folder.appendingPathComponent("Neighbour")
        let remote = try Library(other, create: true)
        let remoteGoal = try remote.save(Record(title: "Frontier of a set", content: .goal(Goal(objective: "private details"))))
        try remote.save(Record(title: "private note", content: .note(Note(blocks: [Block(text: "private material")]))))
        let brief = try WorkspaceBrief(library: remote, excluding: library.id)
        XCTAssertThrowsError(try WorkspaceBrief(library: library, excluding: library.id))
        let goal = try library.save(Record(title: "My goal", content: .goal(Goal())))
        let desk = Desk()
        desk.library = library
        desk.state = try library.read()
        desk.visit(.item(goal.id))
        desk.workspaceChat()
        let chat = try XCTUnwrap(desk.chat)
        XCTAssertNil(desk.goal)
        XCTAssertNil(desk.defaultChat(nil))
        XCTAssertTrue(desk.isWorkspaceChat)
        desk.access = .full
        desk.linkedWorkspaces = [brief]
        let context = try desk.nextContext.assemble(in: library, state: library.read())
        XCTAssertTrue(context.text.contains(remoteGoal.title))
        XCTAssertFalse(context.text.contains("private"))
        XCTAssertFalse(context.text.contains(remoteGoal.id.uuidString))
        XCTAssertFalse(context.text.contains(folder.path))
        XCTAssertFalse(context.inventory?.isEmpty ?? true)
        XCTAssertNil(try library.read().current[remoteGoal.id])
        desk.access = .scoped
        XCTAssertThrowsError(try desk.nextContext.assemble(in: library, state: library.read()))
        var wrong = chat.record
        wrong.goals = [goal.id]
        XCTAssertThrowsError(try library.save(wrong, base: chat.revision))
        desk.visit(.item(goal.id))
        XCTAssertFalse(desk.isWorkspaceChat)
        XCTAssertTrue(desk.linkedWorkspaces.isEmpty)
        desk.workspaceChat()
        XCTAssertEqual(desk.chat?.id, chat.id)
        XCTAssertTrue(desk.linkedWorkspaces.isEmpty)
    }

    func testOneDraftRetainsSeparateStepsAndTheirExactEvidence() async throws {
        let source = try library.save(Record(title: "Groups", content: .note(Note(blocks: [
            Block(text: "The kernel contains N."), Block(text: "Inverses and products are preserved.")
        ]))))
        let selection = source.reference(block: source.record.content.note?.blocks.first?.id)
        let tools = try toolset(ContextRequest(selection: selection), review: true)
        var index = CitationIndex()
        index.add(source, at: source.ref, key: "R1")
        await tools.prepareCitations(index)
        let schema = try XCTUnwrap(WorkspaceTools.tools.first { $0.name == "save_note" }).inputSchema
        XCTAssertEqual(schema["properties"]["sections"]["type"].string, "array")
        XCTAssertFalse(schema["required"].array?.contains(.string("sections")) == true)
        func draft(_ extra: ProviderJSON) async throws -> ProviderToolResult {
            try await tools.handle(.init(requestID: tools.task, id: UUID().uuidString, name: "save_note", arguments: .object([
                "title": .string("Equal representatives"), "role": .string("Assumption"),
                "text": .string(#"$N\subseteq\ker f$ [[R1:b1]]"#), "sections": extra, "why": .string("Keep the proof.")
            ])))
        }
        let proof: ProviderJSON = .object(["role": .string("Proof"), "text": .string(#"$f(h^{-1}g)=f(h)^{-1}f(g)$. [[R1:b2]]"#)])
        for invalid: ProviderJSON in [.string("text"), .array(Array(repeating: proof, count: WorkspaceTools.maxNoteSections)),
                                      .array([proof, .object(["text": .string("Unlabeled")])]),
                                      .array([proof, .object(["role": .string("Lemma"), "text": .string("Unknown")])]),
                                      .array([proof, .object(["role": .string("Proof"), "text": .string(" ")])])] {
            let rejected = try await draft(invalid)
            XCTAssertFalse(rejected.success)
            XCTAssertTrue(try library.read().records(.proposal).isEmpty)
        }
        let result = try await draft(.array([proof, .object(["role": .string("Code"), "text": .string("[[R1:b2]]")])]))
        XCTAssertTrue(result.success, result.text)
        XCTAssertEqual(try library.read().records(.note).map(\.id), [source.id])
        let suggestion = try XCTUnwrap(library.read().records(.proposal).first)
        let pending = try XCTUnwrap(suggestion.record.content.proposal?.proposedRecord().content.note)
        let sections = pending.blocks.map(PaperSection.init)
        XCTAssertEqual(sections.compactMap { $0.links?.first?.resolved?.block }, source.record.content.note?.blocks.map(\.id))
        XCTAssertEqual(pending.sources, [selection])
        XCTAssertEqual(pending.blocks.compactMap { $0.citations.first?.block }, source.record.content.note?.blocks.map(\.id))
        XCTAssertTrue(pending.blocks[2].citations.isEmpty)
        XCTAssertTrue(pending.reviewSources.isEmpty)
        let saved = try XCTUnwrap(library.review(suggestion, accept: true))
        let note = try XCTUnwrap(Library(folder).get(saved.id).record.content.note)
        XCTAssertEqual(pending, note)
        XCTAssertTrue(note.draft)
        XCTAssertEqual(note.blocks.map(\.role), [.assumption, .proof, .code])
        XCTAssertEqual(Set(note.blocks.map(\.id)).count, 3)
        XCTAssertTrue(note.blocks.allSatisfy { $0.author == "Agent" })
        let targets = note.blocks.compactMap { $0.inlineLinks?.first?.resolved }
        XCTAssertEqual(targets.map(\.revision), [source.revision, source.revision])
        XCTAssertEqual(targets.compactMap(\.block), source.record.content.note?.blocks.map(\.id))
        XCTAssertEqual(note.blocks.last?.text, "[[R1:b2]]")
        XCTAssertNil(note.blocks.last?.inlineLinks)
        var next = CitationIndex()
        next.add(saved, at: saved.ref, key: "T1")
        XCTAssertEqual(try next.exact("[[T1:b2]]").block, note.blocks[1].id)
    }

    func testMatchingMarkdownDoesNotEraseEditableSections() async throws {
        let home = try library.save(Record(title: "Maps", content: .goal(Goal())))
        let tools = try toolset(ContextRequest(goal: home.id))
        let prose = ["title": "Map", "text": "Claim\n\n**Proof.** Done."]
        let flat = try await call(tools, "save_note", prose)
        XCTAssertTrue(flat.success)
        for _ in 0..<2 {
            let separated = try await tools.handle(.init(requestID: tools.task, id: UUID().uuidString, name: "save_note",
                arguments: .object(["title": .string("Map"), "text": .string("Claim"),
                                    "sections": .array([.object(["role": .string("Proof"), "text": .string("Done.")])])])))
            XCTAssertTrue(separated.success, separated.text)
        }
        let notes = try library.read().records(.note)
        XCTAssertEqual(notes.compactMap { $0.record.content.note?.blocks.count }.sorted(), [1, 2])
        XCTAssertEqual(Set(notes.map(\.record.text)), [try XCTUnwrap(prose["text"])])
    }

    func testNoteContextReusesOnlyTheSamePassageWithinOneNote() throws {
        let book = try library.save(Record(title: "Two hypotheses", content: .note(Note(blocks: [
            Block(text: "The origin is fixed. The radius is positive.")
        ]))))
        let section = try XCTUnwrap(book.record.content.note?.blocks.first?.id)
        let fixed = book.reference(block: section, quote: "The origin is fixed.")
        let positive = book.reference(block: section, quote: "The radius is positive.")
        let link = InlineLink(text: "[[R1]]", label: "Original text", targets: [positive])
        let note = Note(blocks: [
            Block(text: "Check both.", citations: [fixed, positive]),
            Block(text: "Use the sign. [[R1]]", citations: [positive], inlineLinks: [link]),
            Block(text: "Use the center.", citations: [fixed])
        ])
        let item = try library.save(Record(title: "Apply", content: .note(note)))
        let context = try ContextRequest(selection: item.ref).assemble(in: library, state: library.read())
        let excerpt = try XCTUnwrap(context.excerpts.first { $0.reference.record == item.id })
        XCTAssertEqual(excerpt.text.components(separatedBy: fixed.quote).count, 2)
        XCTAssertEqual(excerpt.text.components(separatedBy: positive.quote).count, 2)
        XCTAssertTrue(excerpt.text.contains("Use the sign. (citation 2)"))
        XCTAssertTrue(excerpt.text.contains("Use the center.\nCitation 1\n"))
        XCTAssertFalse(excerpt.text.contains("[[R1]]"))
        XCTAssertEqual(try library.get(item.id).record.content.note, note)
    }

    @MainActor func testCitationTrailRestoresTheProofAsTheNextQuestionContext() throws {
        let (definition, proof) = (Block(role: .definition, text: "Coset"), Block(role: .proof, text: "Suppose..."))
        let note = try library.save(Record(title: "Classes", content: .note(Note(blocks: [definition, proof]))))
        let companion = try library.save(Record(title: "Companion", content: .note(Note(blocks: [Block(text: "Other")]))))
        let desk = Desk()
        desk.library = library
        desk.state = try library.read()
        desk.access = .full
        let first = note.reference(block: definition.id)
        let second = note.reference(block: proof.id)
        desk.visit(.item(note.id), anchor: first)
        desk.selectSection(proof.id, in: note)
        desk.openCitation(InlineLink(text: "Earlier", label: "Definition", targets: [first]))
        XCTAssertEqual(desk.nextContext.selection, first)
        desk.back()
        XCTAssertEqual(desk.nextContext.selection, second)
        desk.openCitation(InlineLink(text: "See also", label: "Companion", targets: [companion.ref]))
        XCTAssertEqual(desk.location.anchor, second)
        XCTAssertEqual(desk.referencePane?.ref, companion.ref)
        XCTAssertEqual(desk.nextContext.selection, second)
        desk.back()
        XCTAssertNil(desk.referencePane)
        XCTAssertEqual(desk.location.anchor, second)
        XCTAssertEqual(desk.nextContext.selection, second)
        desk.forward()
        XCTAssertEqual(desk.referencePane?.ref, companion.ref)
        XCTAssertEqual(desk.nextContext.selection, second)
    }

    @MainActor func testDashboardResumesTheExactSectionAndCompanionOnlyForItsOriginalRevision() throws {
        let step = Block(text: "Choose two elements.")
        let note = try library.save(Record(title: "Counting", content: .note(Note(blocks: [step]))))
        let reading = try library.save(Record(title: "Lemma", content: .note(Note())))
        let desk = Desk(isolated: true)
        desk.library = library
        desk.state = try library.read()
        let target = note.reference(block: step.id)
        desk.visit(.item(note.id), anchor: target)
        desk.openReference(reading.ref)
        desk.visit(.home)
        XCTAssertEqual(desk.continuation?.id, note.id)
        desk.resumeLastVisit()
        XCTAssertEqual(desk.location.anchor, target)
        XCTAssertEqual(desk.referencePane?.ref, reading.ref)
        desk.back()
        XCTAssertEqual(desk.location.screen, .home)
        var edited = note.record
        edited.content = .note(Note(blocks: [Block(text: "A replacement section.")]))
        let updated = try library.save(edited, base: note.revision)
        desk.accept(updated)
        desk.resumeLastVisit()
        XCTAssertEqual(desk.selected?.revision, updated.revision)
        XCTAssertNil(desk.location.anchor)
        XCTAssertNil(desk.referencePane)
        desk.visit(.home)
        edited.archived = true
        desk.accept(try library.save(edited, base: updated.revision))
        XCTAssertNil(desk.continuation)
        desk.resumeLastVisit()
        XCTAssertEqual(desk.location.screen, .home)
    }

    @MainActor func testReferenceKeepsTheOriginVisibleAndRespectsPinnedPanels() throws {
        let note = try library.save(Record(title: "Proof", content: .note(Note())))
        let source = try library.save(Record(title: "Lemma", content: .note(Note())))
        let desk = Desk()
        desk.library = library
        desk.state = try library.read()
        desk.visit(.item(note.id))
        desk.viewport = CGSize(width: 1728, height: 1117)
        XCTAssertTrue(desk.display.inspector)
        desk.openReference(source.ref)
        XCTAssertFalse(desk.display.inspector)
        XCTAssertTrue(desk.display(using: PanelChoices(inspector: true)).inspector)
        desk.closeReference()
        XCTAssertTrue(desk.display.inspector)
        desk.viewport = CGSize(width: 990, height: 746)
        desk.openCitation(InlineLink(text: "Lemma", label: "Show", targets: [source.ref]), fromInspector: true)
        XCTAssertTrue(desk.display.inspector)
        XCTAssertEqual(desk.selected?.id, note.id)
        desk.back()
        desk.forward()
        XCTAssertTrue(desk.display.inspector)
        XCTAssertEqual(desk.referencePane?.ref, source.ref)
    }

    @MainActor func testReferenceKeepsChatDraftPinAndEarlierTurnWithoutTakingOver() throws {
        let reading = try library.save(Record(title: "Pinned", content: .note(Note())))
        let chat = try library.save(Record(title: "Reading", content: .conversation(Dialogue())))
        let turn = Turn(mode: .teach, question: "Where?", answer: "Here.", status: .finished)
        let other = try library.save(Record(title: "Elsewhere", content: .conversation(Dialogue(turns: [turn]))))
        let target = other.reference(block: turn.id)
        var edit = other.record
        edit.content.conversation?.turns = []
        try library.save(edit, base: other.revision)
        let desk = Desk()
        desk.library = library
        desk.state = try library.read()
        desk.visit(.item(chat.id))
        desk.pin(reading.id)
        desk.composer = "Keep my draft."
        desk.openCitation(InlineLink(text: "Prior answer", label: "Earlier", targets: [target]))
        XCTAssertEqual(desk.referencePane?.ref, target)
        XCTAssertEqual(desk.referencePane?.item.record.content.conversation?.turns.first?.answer, "Here.")
        XCTAssertEqual(desk.activeChat, chat.id)
        XCTAssertEqual(desk.selected?.id, chat.id)
        XCTAssertEqual(desk.composer, "Keep my draft.")
        desk.closeReference()
        XCTAssertNil(desk.referencePane)
        XCTAssertEqual(desk.sideDocument?.id, reading.id)
        XCTAssertEqual(desk.composer, "Keep my draft.")
    }

    func testHintsDoNotTriggerSessionDraftsAndQuestionsKeepCompleteMath() throws {
        let hint = Question(chat: UUID(), text: "How do I start?", mode: .hint, options: AgentOptions())
        XCTAssertFalse(hint.retainDraft)
        let request = Question(chat: UUID(), text: "Just the first hint please.", mode: .teach, options: AgentOptions())
        XCTAssertFalse(request.retainDraft)
        XCTAssertTrue(request.allowsTool("read_passage"))
        XCTAssertFalse(request.allowsTool("save_note"))
        XCTAssertFalse(request.allowsTool("organize_study"))
        for text in ["Just one hint on how to compute this sum.", "Only a hint on how you compute the index.",
                     "Only a hint on how you add these fractions.", "Hint only. How would you calculate the slope?"] {
            let about = Question(chat: UUID(), text: text, mode: .teach, options: AgentOptions())
            XCTAssertFalse(about.allowsTool("save_note"), text)
            XCTAssertFalse(about.allowsTool("calculate"), text)
            XCTAssertFalse(about.retainDraft, text)
        }
        let separate = Question(chat: UUID(), text: "Just one hint. Could you also save the exercise?", mode: .teach, options: AgentOptions())
        XCTAssertTrue(separate.allowsTool("save_exercise"))
        XCTAssertFalse(separate.retainDraft)
        let combined = Question(chat: UUID(), text: "Save an exercise and give only a hint.", mode: .hint, options: AgentOptions())
        XCTAssertTrue(combined.allowsTool("save_exercise"))
        let text = "Can you check this product?\n$$" + String(repeating: "x+", count: 80) + "x=81x$$"
        let turn = Turn(mode: .teach, question: text, answer: "There are 81 terms.", status: .finished)
        let chat = try library.save(Record(title: "Product", content: .conversation(Dialogue(turns: [turn]))))
        var note = Note(blocks: [])
        note.retain(turn, in: chat)
        note.retain(turn, in: chat)
        XCTAssertEqual(note.blocks.map(\.role), [.question, .paragraph])
        XCTAssertEqual(note.blocks.map(\.text), [text, turn.answer])
        XCTAssertEqual(note.blocks.last?.citations.last?.block, turn.id)
    }

    func testPlanCreatesLinkedEditableObjectsAndReusesOnlyItsOwnHome() async throws {
        let tools = try toolset()
        let fields = ["subject": "Algebra", "subfield": "Actions", "goal": "Lines",
                      "objective": "Understand the action", "notation": "B fixes a line",
                      "steps": "List the lines\nFind the stabilizer", "why": "Study the action"]
        for _ in 0..<2 {
            let plan = try await call(tools, "organize_study", fields)
            XCTAssertTrue(plan.success, plan.text)
            let note = try await call(tools, "save_note", ["title": "Line", "kind": "Concept", "role": "Definition", "text": "A one-dimensional space."])
            XCTAssertTrue(note.success, note.text)
        }
        let question = try await call(tools, "save_exercise", ["title": "Stabilizers", "prompt": "Which matrices fix the line?", "hints": "Try the first column.\nUse invertibility."])
        XCTAssertTrue(question.success, question.text)
        let state = try Library(folder).read()
        XCTAssertEqual(state.records(.subject).count, 2)
        XCTAssertEqual(state.records(.goal).count, 1)
        let goal = try XCTUnwrap(state.records(.goal).first)
        let subject = try XCTUnwrap(goal.record.subjects.first)
        XCTAssertEqual(state.ancestry(subject).compactMap { state.current[$0]?.title }, ["Actions", "Algebra"])
        XCTAssertEqual(goal.record.content.goal?.path.map(\.title), ["List the lines", "Find the stabilizer"])
        XCTAssertEqual(state.records(.note, goal: goal.id).count, 1)
        let exercise = try XCTUnwrap(state.records(.exercise, goal: goal.id).first?.record.content.exercise)
        XCTAssertEqual(exercise.hints.count, 2)
        XCTAssertTrue(exercise.attempts.isEmpty)
        let other = try library.save(Record(title: "Operators", content: .goal(Goal(notation: "B is an operator"))))
        let second = try toolset(ContextRequest(goal: other.id))
        _ = try await call(second, "save_note", ["title": "Line", "kind": "Concept", "role": "Definition", "text": "A different convention."])
        XCTAssertEqual(try library.read().records(.note).count, 2)
    }

    func testChapterAndExerciseResolveSharedSectionPagesInTheSameEdition() async throws {
        var chapter = Source()
        chapter.pages = 3
        chapter.printedPages = ["1": "21", "2": "22", "3": "23"]
        chapter.units = [SourceUnit(title: "2.1 Rings", first: 1, last: 3), SourceUnit(title: "2.2 Exercises", first: 3, last: 3)]
        let book = try library.save(Record(title: "Chapter", content: .source(chapter)))
        let tools = try toolset(ContextRequest(question: "Study the chapter", fullWorkspace: true))
        let fields = ["record": book.id.uuidString, "goal": "Study maps", "objective": "Read in order",
                      "steps": "§2.1 | Define a ring\n3 | Attempt §2.2", "why": "Read the indicated sections"]
        let setup = try await call(tools, "organize_study", fields)
        XCTAssertTrue(setup.success, setup.text)
        let exercise = try await call(tools, "save_exercise", ["title": "Exercise 1", "prompt": "Show that these maps compose.",
                                                             "page": "3", "section": "2.2", "hints": "Write out the first identity."])
        XCTAssertTrue(exercise.success, exercise.text)
        let saved = try library.read()
        let goal = try XCTUnwrap(saved.records(.goal).first)
        XCTAssertEqual(goal.record.content.goal?.primarySource, book.id)
        XCTAssertEqual(saved.current[book.id]?.record.goals, [goal.id])
        let steps = try XCTUnwrap(goal.record.content.goal?.path)
        XCTAssertEqual(steps.map { $0.source?.unit }, chapter.units.map(\.id))
        XCTAssertEqual(steps.map { $0.source?.page }, [1, 3])
        let exact = try XCTUnwrap(saved.records(.exercise).first?.record.content.exercise?.source)
        XCTAssertEqual(exact.record, book.id)
        XCTAssertEqual(exact.page, 3)
        XCTAssertEqual(exact.printedPage, "23")
        XCTAssertEqual(exact.unit, chapter.units.last?.id)
        let blocked = try toolset(ContextRequest(excluded: [book.id], fullWorkspace: true))
        let refusal = try await call(blocked, "organize_study", fields)
        XCTAssertFalse(refusal.success)
        let invalid = try await call(tools, "save_exercise", ["title": "Unknown", "prompt": "Wrong", "section": "2.2", "page": "1"])
        XCTAssertFalse(invalid.success)
        XCTAssertEqual(try library.read().records(.exercise).count, 1)
    }

    @MainActor func testStartAndHistoryShareOneComposerAndKeepDraftSettings() throws {
        let desk = Desk()
        desk.library = library
        desk.state = try library.read()
        desk.viewport = CGSize(width: 2560, height: 1440)
        XCTAssertTrue(desk.starting)
        XCTAssertFalse(desk.display.inspector)
        desk.composer = "Start a study."
        desk.access = .scoped
        desk.mode = .example
        let chat = try desk.modelChat()
        XCTAssertEqual(desk.location.screen, .item(chat))
        XCTAssertEqual(desk.composer, "Start a study.")
        XCTAssertEqual(desk.access, .scoped)
        XCTAssertEqual(desk.mode, .example)
        XCTAssertFalse(desk.display.inspector)
        desk.inspect = true
        desk.inspector = .history
        XCTAssertTrue(desk.display.inspector)
        desk.focusAgent()
        XCTAssertFalse(desk.display.inspector)
        XCTAssertEqual(desk.composer, "Start a study.")
        XCTAssertEqual(try library.read().records(.conversation).count, 1)
    }

    @MainActor func testFullFocusUsesCurrentReadingWithoutReplacingDraftOrSelection() throws {
        var source = Source()
        source.pages = 4
        let book = try library.save(Record(title: "Chapter", content: .source(source)))
        let note = try library.save(Record(title: "Note", content: .note(Note())))
        let desk = Desk()
        desk.library = library
        desk.state = try library.read()
        desk.location = Location(screen: .item(book.id), anchor: book.reference(page: 2))
        desk.composer = "Teach this."
        desk.access = .full
        desk.highlight = book.reference(page: 3, quote: "Private selection")
        XCTAssertEqual(desk.nextContext.selection, book.reference(page: 2))
        XCTAssertNil(desk.attachment)
        XCTAssertEqual(desk.composer, "Teach this.")
        desk.access = .scoped
        XCTAssertNil(desk.nextContext.selection)
        desk.access = .full
        desk.excludedContext = [book.id]
        XCTAssertNil(desk.nextContext.selection)
        desk.attachment = note.ref
        XCTAssertEqual(desk.nextContext.selection, note.ref)
    }

    @MainActor func testPracticeLinkReturnsToTheExistingPDFVisit() throws {
        let section = SourceUnit(title: "Sums", first: 2, last: 2)
        let source = Source(filename: "notes.pdf", original: try library.vault.put(Data("edition".utf8)),
                            pages: 3, units: [section])
        let book = try library.save(Record(title: "Notes", content: .source(source)))
        let page = book.reference(page: 2, unit: section.id)
        let exercise = Exercise(prompt: "Find the sum.", source: page)
        let problem = try library.save(Record(title: "Sum", content: .exercise(exercise)))
        let desk = Desk()
        desk.library = library
        desk.state = try library.read()
        desk.visit(.item(book.id), anchor: book.reference(page: 1))
        desk.readingPages[book.id] = 2
        let point = CGPoint(x: 42, y: 390)
        desk.readingViewport = { ref in
            guard ref == page else { return nil }
            return ReadingViewport(page: 2, point: point, fit: nil, scale: 2.03, continuous: false)
        }
        desk.visit(.item(problem.id))
        desk.follow(page)
        XCTAssertEqual(desk.location.anchor?.page, 2)
        let returned = try XCTUnwrap(desk.returningViewport)
        XCTAssertEqual(returned.scale, 2.03)
        XCTAssertEqual(returned.point, point)
        XCTAssertFalse(returned.continuous)
        XCTAssertEqual(desk.forwardStack.last?.destination.screen, .item(problem.id))
        desk.forward()
        XCTAssertEqual(desk.selected?.id, problem.id)
        let exact = book.reference(page: 2, unit: section.id, quote: "Proof")
        desk.follow(exact)
        XCTAssertNil(desk.returningViewport)
        XCTAssertEqual(desk.location.anchor, exact)
        XCTAssertEqual(desk.backStack.last?.destination.screen, .item(problem.id))
    }

    @MainActor func testFilingPDFKeepsExactChatEditionAndReaderBackPosition() async throws {
        let left = SourceUnit(title: "2.1 Rings", first: 1, last: 3)
        let right = SourceUnit(title: "2.2 Exercises", first: 3, last: 3)
        var chapter = Source(filename: "lesson.pdf", original: try library.vault.put(Data("original".utf8)),
                             pages: 3, units: [left, right])
        let book = try library.save(Record(title: "Lesson", content: .source(chapter)))
        let tools = try toolset(ContextRequest(fullWorkspace: true))
        let result = try await call(tools, "organize_study", ["record": book.id.uuidString, "goal": "Rings",
                        "objective": "Study", "steps": "@sections", "why": "Set up the plan"])
        XCTAssertTrue(result.success, result.text)
        let saved = try library.get(book.id)
        XCTAssertNotEqual(book.revision, saved.revision)
        let original = try await tools.passage(.object(["record": .string(book.id.uuidString),
                                                        "page": .string("3")]), reason: "Confirm source").item
        XCTAssertEqual(original.revision, book.revision)
        let desk = Desk()
        desk.library = library
        desk.state = try library.read()
        desk.access = .full
        desk.visit(.item(book.id))
        desk.readingPages[book.id] = 2
        let exact = book.reference(page: 3, unit: right.id)
        let link = InlineLink(text: "Exercises", label: "Read", targets: [exact])
        desk.openCitation(link)
        XCTAssertNil(desk.panel)
        XCTAssertEqual(desk.openMaterial?.unit, right.id)
        XCTAssertEqual(desk.openMaterial?.page, 3)
        desk.back()
        XCTAssertEqual(desk.location.anchor?.page, 2)
        XCTAssertEqual(link.resolved, exact)

        var revised = saved.record
        chapter.original = try library.vault.put(Data("new printing".utf8))
        revised.content = .source(chapter)
        _ = try library.save(revised, base: saved.revision)
        desk.state = try library.read()
        desk.openCitation(link)
        guard case .previous(let copy, let ref) = desk.panel else { return XCTFail("Crossed editions") }
        XCTAssertEqual(copy.revision, book.revision)
        XCTAssertEqual(ref, exact)
    }

    func testPlanUnderReviewNeverPublishesOrGrantsUnapprovedWork() async throws {
        let tools = try toolset(review: true)
        let result = try await call(tools, "organize_study", ["goal": "Matrices", "subject": "Algebra",
                        "objective": "Choose a basis", "steps": "Compute an example", "why": "Learn by example"])
        XCTAssertTrue(result.success, result.text)
        XCTAssertTrue(result.text.contains("Awaiting review"))
        let state = try library.read()
        XCTAssertTrue(state.records(.subject).isEmpty)
        XCTAssertTrue(state.records(.goal).isEmpty)
        XCTAssertEqual(state.proposals.count, 2)
        let proposal = try XCTUnwrap(state.proposals.first { $0.title == "Matrices" })
        XCTAssertThrowsError(try library.review(proposal, accept: true))
        let home = try XCTUnwrap(state.proposals.first { $0.title == "Algebra" })
        let goalChange = try XCTUnwrap(proposal.record.content.proposal)
        XCTAssertEqual(goalChange.obstacle(in: state)?.requiredReview, home.id)
        let subject = try XCTUnwrap(library.review(home, accept: true))
        XCTAssertNil(goalChange.obstacle(in: try library.read()))
        let goal = try XCTUnwrap(library.review(proposal, accept: true))
        XCTAssertEqual(goal.record.subjects, [subject.id])
        let plan = try XCTUnwrap(goal.record.content.goal)
        let first = try XCTUnwrap(plan.path.first)
        XCTAssertTrue(plan.summaryWithPath.contains(first.id.uuidString))
        XCTAssertFalse(plan.outline(includeReferences: false).contains(first.id.uuidString))
    }

    func testAgentCanPrepareCourseChatsWithoutStartingLessons() async throws {
        let fields = ["goal": "Symmetry", "objective": "Count orbits", "steps": "Lecture 1\nTutorial 1", "kind": "Course"]
        let tools = try toolset()
        let result = try await call(tools, "organize_study", fields)
        XCTAssertTrue(result.success, result.text)
        let state = try library.read()
        let goal = try XCTUnwrap(state.records(.goal).first)
        XCTAssertEqual(goal.record.content.goal?.kind, .course)
        let steps = try XCTUnwrap(goal.record.content.goal?.path)
        XCTAssertEqual(steps.count, 2)
        XCTAssertTrue(state.records(.conversation).isEmpty)
        XCTAssertNotEqual(try CourseDiscussion(goal: goal.id, step: steps[0].id, in: state).record.id,
                          try CourseDiscussion(goal: goal.id, step: steps[1].id, in: state).record.id)
    }

    func testUnsourcedNumberedStepsAreNotReferencesToAnImaginaryPDF() async throws {
        let tools = try toolset()
        let setup = try await call(tools, "organize_study", ["goal": "Lines", "steps": "1 | Count vectors\n2 | Divide into lines",
                                                              "objective": "Learn to count", "why": "Plan"])
        XCTAssertTrue(setup.success, setup.text)
        let plan = try XCTUnwrap(library.read().records(.goal).first?.record.content.goal)
        XCTAssertEqual(plan.path.map(\.title), ["Count vectors", "Divide into lines"])
        XCTAssertTrue(plan.path.allSatisfy { $0.source == nil })
    }

    func testReviewedPlanCanFileTheInitiatingChatOnlyAtItsReviewedRevision() throws {
        let turnID = UUID()
        let plan = Record(title: "Panel counts", content: .goal(Goal()))
        let change = try library.submit(plan, target: nil, explanation: "Make a plan", role: "plan", turn: turnID, review: true)
        let turn = Turn(id: turnID, mode: .teach, question: "Teach me", answer: "Start here", status: .finished,
                        changes: [.init(change, reason: "Plan")])
        let chat = try library.save(Record(title: "Start", content: .conversation(Dialogue(turns: [turn]))))
        let state = try library.read()
        XCTAssertNil(state.current[plan.id])
        XCTAssertTrue(chat.record.goals.isEmpty)
        XCTAssertEqual(state.startingChat(for: change), chat)
        var renamed = chat.record
        renamed.title = "Newer title"
        let next = try library.save(renamed, base: chat.revision)
        XCTAssertThrowsError(try library.review(change, accept: true, fileChat: chat.ref))
        XCTAssertNil(try library.read().current[plan.id])
        XCTAssertEqual(try library.review(change, accept: true, fileChat: next.ref)?.record, plan)
        let filed = try library.get(chat.id)
        XCTAssertEqual(filed.record.goals, [plan.id])
        XCTAssertEqual(filed.record.title, renamed.title)
        XCTAssertEqual(filed.record.content, chat.record.content)
        XCTAssertEqual(filed.parents, [next.revision])
        XCTAssertEqual(try library.read().records(.conversation, goal: plan.id).map(\.id), [chat.id])
    }

    func testExplicitListDoesNotCreateAnExtraDraftOrSubject() async throws {
        var q = Question(chat: UUID(), text: "Create a goal and save one exercise. No other changes.", mode: .example, options: AgentOptions(access: .full))
        XCTAssertFalse(q.retainDraft)
        XCTAssertFalse(q.allowsTool("save_note"))
        XCTAssertTrue(q.allowsTool("organize_study"))
        XCTAssertTrue(q.allowsTool("save_exercise"))
        let manifest = try ContextRequest().assemble(in: library, state: library.read())
        let tools = WorkspaceTools(library: library, task: q.id, context: manifest, mode: q.mode, options: q.options, hooks: AgentHooks(), question: q)
        let setup = try await call(tools, "organize_study", ["goal": "Flags", "subject": "Algebra", "subfield": "Groups",
                                                              "steps": "Identify a line", "objective": "Count flags", "why": "Plan"])
        XCTAssertTrue(setup.success, setup.text)
        let extra = try await call(tools, "save_note", ["title": "Extra", "text": "Unrequested"])
        XCTAssertFalse(extra.success)
        XCTAssertTrue(try library.read().records(.subject).isEmpty)
        XCTAssertTrue(try library.read().records(.note).isEmpty)
        q.text = "Create one Python project. No execution, notes or other changes."
        XCTAssertTrue(q.allowsTool("create_project"))
        XCTAssertFalse(q.allowsTool("save_note"))
        XCTAssertFalse(q.allowsTool("run_project"))
        XCTAssertFalse(q.retainDraft)
        q.text = "Save a definition under the subject Algebra. Do not change anything else."
        XCTAssertTrue(q.allowsTool("save_note"))
        XCTAssertFalse(q.retainDraft)
    }

    func testExclusionSurvivesSearchReadAndEditWithWorkspaceAccess() async throws {
        let marker = "FibreCardinality"
        let block = Block(text: marker + " private entry")
        let hidden = try library.save(Record(title: "Private", content: .note(Note(blocks: [block]))))
        try library.save(Record(title: "Shared", content: .note(Note(blocks: [Block(text: marker + " allowed entry")]))))
        let tools = try toolset(ContextRequest(excluded: [hidden.id]))
        let matches = try await call(tools, "search_workspace", ["query": marker, "literal": "yes"])
        XCTAssertTrue(matches.text.contains("allowed entry"))
        XCTAssertFalse(matches.text.contains("private entry"))
        let ref = ["record": hidden.id.uuidString, "revision": hidden.revision, "block": block.id.uuidString]
        let read = try await call(tools, "read_passage", ref)
        XCTAssertFalse(read.success)
        XCTAssertFalse(read.text.contains(marker))
        let edit = try await call(tools, "edit_text", ref.merging(["text": "Replaced"]) { _, x in x })
        XCTAssertFalse(edit.success)
        XCTAssertEqual(try library.get(hidden.id).revision, hidden.revision)
    }

    func testRelatedWorkspaceExcerptsAreBoundedDistinctAndOptional() throws {
        let goal = try library.save(Record(title: "Current project", content: .goal(Goal(notation: "T means a transformation"))))
        let local = try library.save(Record(title: "Incidence geometry", content: .note(Note()), goals: [goal.id]))
        let unrelated = try library.save(Record(title: "Other course", content: .note(Note())))
        var matches = [UUID]()
        for index in 0..<7 {
            matches.append(try library.save(Record(title: "Incidence geometry \(index)", content: .note(Note()))).id)
        }
        let state = try library.read()
        var request = ContextRequest(goal: goal.id, question: "Explain incidence geometry")
        let scoped = try request.assemble(in: library, state: state)
        XCTAssertEqual(Set(scoped.excerpts.map(\.id)), [local.id, goal.id])
        request.fullWorkspace = true
        request.excluded.insert(matches[6])
        let full = try request.assemble(in: library, state: state)
        XCTAssertEqual(full.excerpts.first?.id, goal.id)
        XCTAssertEqual(full.excerpts.dropFirst().first?.id, local.id)
        XCTAssertEqual(full.excerpts.filter { matches.contains($0.id) }.count, 3)
        XCTAssertFalse(full.text.contains("Other course"))
        XCTAssertFalse(full.revisions.keys.contains(unrelated.id))
        XCTAssertFalse(full.revisions.keys.contains(matches[6]))
        XCTAssertTrue(full.text.contains("Keep local meanings distinct"))
    }

    func testNegativeInstructionsRemoveMutationOrExecutionEvenWithFullAccess() {
        var question = Question(chat: UUID(), text: "No edits or computations.", mode: .example,
                                options: AgentOptions(access: .full, literature: true))
        XCTAssertEqual(Set(WorkspaceTools.tools.map(\.name).filter(question.allowsTool)), ["search_workspace", "read_passage"])
        question.text = "Teach and formalize it in Lean. Do not run code."
        XCTAssertTrue(question.allowsTool("create_project"))
        XCTAssertFalse(question.allowsTool("run_project"))
        XCTAssertFalse(question.allowsTool("lean_goals"))
        XCTAssertTrue(question.allowsTool("find_literature"))
        question.options.literature = false
        XCTAssertFalse(question.allowsTool("find_literature"))
    }

    func testDependencyCanBeRequestedWithoutTextEditsOrAnotherNote() {
        var question = Question(chat: UUID(), text: "Record this as a premise. Do not change the text, create another note, or settle for an association.", mode: .example, options: AgentOptions())
        XCTAssertTrue(question.allowsTool("bind_premise"))
        XCTAssertFalse(question.allowsTool("edit_text"))
        XCTAssertFalse(question.allowsTool("save_note"))
        XCTAssertFalse(question.retainDraft)
        question.text = "Explain the premise. No new notes."
        XCTAssertFalse(question.allowsTool("bind_premise"))
        XCTAssertFalse(question.retainDraft)
        question.text = "Do not run code. Create a study note."
        XCTAssertTrue(question.allowsTool("save_note"))
        XCTAssertTrue(question.retainDraft)
    }

    func testBindPremiseUsesExactRevisionsAndRefusesStaleApproval() async throws {
        let first = try library.save(Record(title: "Size", content: .note(Note(blocks: [Block(text: "q + 1")]))))
        let step = try library.save(Record(title: "Remaining", content: .note(Note(blocks: [Block(text: "q - 1")]))))
        var links = CitationIndex()
        links.add(first, at: first.ref, key: "R1")
        links.add(step, at: step.ref, key: "R2")
        let fields = ["step": "[[R2:b1]]", "premise": "[[R1:b1]]", "requirement": "The endpoints are distinct.", "why": "Exclude both endpoints."]
        let excluded = try toolset(ContextRequest(excluded: [first.id]))
        await excluded.prepareCitations(links)
        let result = try await call(excluded, "bind_premise", fields)
        XCTAssertFalse(result.success)
        let pending = try toolset(review: true)
        await pending.prepareCitations(links)
        let suggested = try await call(pending, "bind_premise", fields)
        XCTAssertTrue(suggested.success, suggested.text)
        XCTAssertEqual(try library.get(step.id), step)
        let change = try XCTUnwrap(library.read().records(.proposal).first)
        XCTAssertEqual(change.record.content.proposal?.proposedPremise?.reference.block, first.record.content.note?.blocks.first?.id)
        let tools = try toolset()
        await tools.prepareCitations(links)
        let saved = try await call(tools, "bind_premise", fields)
        XCTAssertTrue(saved.success, saved.text)
        let applied = try library.get(step.id)
        let premise = try XCTUnwrap(applied.record.content.note?.blocks.first?.premises.first)
        XCTAssertEqual(premise.reference.revision, first.revision)
        XCTAssertEqual(premise.reference.block, first.record.content.note?.blocks.first?.id)
        XCTAssertEqual(applied.record.text, step.record.text)
        XCTAssertTrue(applied.record.refers(to: [first.id]))
        XCTAssertTrue(try library.read().reviewSteps.isEmpty)
        var edit = first.record
        try edit.edit(text: "q")
        try library.save(edit, base: first.revision)
        XCTAssertEqual(try library.read().reviewSteps.map(\.note), [step.id])
        XCTAssertThrowsError(try library.review(change, accept: true))
        let stale = try await call(tools, "bind_premise", fields)
        XCTAssertFalse(stale.success)
    }

    func testReviewDetectsRevisedPremiseWithoutAnyChangeToTheProof() async throws {
        let source = try library.save(Record(title: "Panel", content: .note(Note(blocks: [Block(text: "q + 1")]))))
        let claim = try library.save(Record(title: "Proof", content: .note(Note(blocks: [Block(text: "q - 1")]))))
        var links = CitationIndex()
        links.add(source, at: source.ref, key: "T1")
        links.add(claim, at: claim.ref, key: "T2")
        let pending = try toolset(review: true)
        await pending.prepareCitations(links)
        let result = try await call(pending, "bind_premise", ["step": "[[T2]]", "premise": "[[T1]]", "why": "Subtract two."])
        XCTAssertTrue(result.success, result.text)
        let proposal = try XCTUnwrap(library.read().records(.proposal).first)
        var edit = source.record
        try edit.edit(text: "q")
        try library.save(edit, base: source.revision)
        XCTAssertNotNil(try proposal.record.content.proposal?.obstacle(in: library.read()))
        XCTAssertThrowsError(try library.review(proposal, accept: true)) {
            XCTAssertTrue($0.localizedDescription.contains("premise"))
        }
        XCTAssertEqual(try library.get(claim.id), claim)
        XCTAssertNil(try library.review(proposal, accept: false))
    }

    private func pagedBook() throws -> Saved {
        var book = Source(filename: "scan.pdf", original: try library.vault.put(Data("scanned".utf8)),
                          pages: 8, units: [SourceUnit(title: "Motion", first: 1, last: 3)], printedPages: ["3": "17"])
        for page in 1...7 {
            try book.transcribe(page: page, recognized: nil, text: "Line on \(page)" + (page == 4 ? String(repeating: "x", count: 22_000) : ""))
        }
        return try library.save(Record(title: "Lecture", content: .source(book)))
    }

    func testTutorRecoversAnInvalidQueryWithoutWeakeningTheSearchField() async throws {
        guard let path = ProcessInfo.processInfo.environment["FORMALITH_TEST_SEARCH"] else {
            throw XCTSkip("Set FORMALITH_TEST_SEARCH to the built search helper.")
        }
        UserDefaults.standard.register(defaults: ["tool.formalith-search": path])
        let section = Block(text: "Expanded at (x + y")
        let note = try library.save(Record(title: "Taylor", content: .note(Note(blocks: [section, Block(text: "Other private detail")]))))
        let hidden = try library.save(Record(title: "Hidden", content: .note(Note(blocks: [Block(text: "Another (x + y")]))))
        let syntax = "(x + y"
        let strict = try PassageSearch.run(syntax, library: library, entries: [note], literal: false)
        XCTAssertEqual(strict.coverage, .unavailable)
        XCTAssertTrue(strict.message?.contains("syntax") == true, strict.message ?? "")
        let tools = try toolset(ContextRequest(excluded: [hidden.id]))
        let reply = try await call(tools, "search_workspace", ["query": syntax])
        XCTAssertTrue(reply.text.contains("Expanded at"), reply.text)
        XCTAssertFalse(reply.text.contains("Another"))
        XCTAssertFalse(reply.text.contains("syntax"))
        let excerpt = try await call(tools, "read_passage", ["record": "[[T1]]"])
        XCTAssertTrue(excerpt.text.contains(section.text), excerpt.text)
        XCTAssertFalse(excerpt.text.contains("Other private detail"))
        let words = try await call(tools, "search_workspace", ["query": "Taylor: Expanded"])
        XCTAssertTrue(words.text.contains(section.text), words.text)
        XCTAssertFalse(words.text.contains("syntax"))
        let none = try await call(tools, "search_workspace", ["query": "notatrace"])
        XCTAssertTrue(none.text.contains("No matching"), none.text)
    }

    func testIssuedPageKeysRespectScopeEditionAndSelection() async throws {
        let book = try pagedBook()
        let request = ContextRequest(companions: [book.reference(page: 3)])
        let manifest = try request.assemble(in: library, state: library.read())
        let tools = WorkspaceTools(library: library, task: UUID(), context: manifest, mode: .teach, options: AgentOptions(), hooks: AgentHooks())
        var index = CitationIndex()
        index.add(book, at: book.reference(page: 3), key: "R3")
        await tools.prepareCitations(index)
        let page = try await call(tools, "read_passage", ["record": "[[R3]]"])
        XCTAssertTrue(page.success, page.text.clipped(90))
        XCTAssertTrue(page.text.contains("Line on 3"))
        let pinned = try await call(tools, "read_passage", ["record": "[[T1]]"])
        XCTAssertTrue(pinned.text.contains("Line on 3"), pinned.text.clipped(90))
        for fields in [["record": "[[R3]]", "page": "2,3"], ["record": "[[R3]]", "revision": "other"],
                       ["record": "[[T1:p2]]"], ["record": "[[T56]]"], ["record": "[[H1]]"]] {
            let denied = try await call(tools, "read_passage", fields)
            XCTAssertFalse(denied.success, denied.text.clipped(90))
            XCTAssertFalse(denied.text.contains("Line on"))
        }
    }

    func testMetadataMatchDoesNotInventAPassageOrFollowAChangedNote() async throws {
        var record = Record(title: "Taylor", content: .note(Note(blocks: [Block(text: "First draft")])))
        record.tags = ["Series"]
        let note = try library.save(record)
        let tools = try toolset()
        let reply = try await call(tools, "search_workspace", ["query": "Series", "literal": "yes"])
        XCTAssertTrue(reply.text.contains("metadata match only"), reply.text)
        XCTAssertFalse(reply.text.contains("First draft"))
        record.content = .note(Note(blocks: [Block(text: "Different draft")]))
        try library.save(record, base: note.revision)
        let stale = try await call(tools, "read_passage", ["record": "[[T1]]"])
        XCTAssertFalse(stale.success)
        XCTAssertFalse(stale.text.contains("Different draft"))
    }

    func testSearchPassageKeyReadsOnlyMatchingReply() async throws {
        let first = Turn(mode: .discuss, question: "About pullbacks", answer: "Chosen answer", status: .finished)
        let other = Turn(mode: .discuss, question: "Later", answer: "Unrelated answer", status: .finished)
        let chat = try library.save(Record(title: "Geometry", content: .conversation(Dialogue(turns: [first, other]))))
        let tools = try toolset()
        let result = try await call(tools, "search_workspace", ["query": "pullbacks", "literal": "yes"])
        XCTAssertTrue(result.text.contains("[[T1]]"))
        let read = try await call(tools, "read_passage", ["record": "[[T1]]"])
        XCTAssertTrue(read.text.contains(first.answer), read.text)
        XCTAssertFalse(read.text.contains(other.answer))
        let mismatch = try await call(tools, "read_passage", ["record": "[[T1]]", "block": other.id.uuidString])
        XCTAssertFalse(mismatch.success)
        let restricted = try toolset(ContextRequest(selection: chat.reference(block: first.id, quote: "Chosen")))
        var index = CitationIndex()
        index.add(chat, at: chat.reference(block: first.id), key: "R1")
        await restricted.prepareCitations(index)
        let part = try await call(restricted, "read_passage", ["record": "[[R1]]"])
        XCTAssertEqual(part.text, "Chosen")
    }

    func testPassagesShareOneReadAndKeepIndependentCitations() async throws {
        let book = try pagedBook()
        let tools = try toolset(ContextRequest(selection: book.reference(page: 1)))
        let reply = try await call(tools, "read_passage", ["record": book.id.uuidString, "page": "4, 2–3, 5-7"])
        XCTAssertTrue(reply.success, reply.text.clipped(150))
        XCTAssertLessThanOrEqual(reply.text.count, 20_000)
        XCTAssertTrue(reply.text.contains("excerpt"))
        XCTAssertTrue(reply.text.contains("p. 17 · PDF 3"))
        let index = await tools.citations
        for (offset, page) in [4, 2, 3, 5, 6, 7].enumerated() {
            XCTAssertTrue(reply.text.contains("Line on \(page)"))
            let link = try index.exact("[[T\(offset + 1)]]")
            XCTAssertEqual(link, book.reference(page: page, unit: book.record.content.source?.uniqueUnit(on: page)?.id))
        }
    }

    func testPassageBatchFailsBeforeIssuingAnyCitation() async throws {
        let book = try pagedBook()
        let tools = try toolset(ContextRequest(selection: book.reference(page: 2)))
        for pages in ["1-7", "0,1", "3-2", "1-2,2", "1,2,", "", "1,8", "2-9223372036854775807", "2-3-4", "1,9"] {
            let reply = try await call(tools, "read_passage", ["record": book.id.uuidString, "page": pages])
            XCTAssertFalse(reply.success, pages)
            XCTAssertFalse(reply.text.contains("Line on"))
        }
        let single = try await call(tools, "read_passage", ["record": book.id.uuidString, "page": "1"])
        XCTAssertTrue(single.text.contains("[[T1]]"))
        let privateTools = try toolset(ContextRequest(excluded: [book.id]))
        let blocked = try await call(privateTools, "read_passage", ["record": book.id.uuidString, "page": "1,2"])
        XCTAssertFalse(blocked.success)
    }

    func testOneCompanionPageDoesNotGrantAWholeBatch() async throws {
        let book = try pagedBook()
        let request = ContextRequest(companions: [book.reference(page: 1), book.reference(page: 3)])
        let manifest = try request.assemble(in: library, state: library.read())
        let tools = WorkspaceTools(library: library, task: UUID(), context: manifest, mode: .teach, options: AgentOptions(), hooks: AgentHooks())
        let denied = try await call(tools, "read_passage", ["record": book.id.uuidString, "page": "1-3"])
        XCTAssertFalse(denied.success)
        XCTAssertTrue(denied.text.contains("Skipped"))
        let allowed = try await call(tools, "read_passage", ["record": book.id.uuidString, "page": "1,3"])
        XCTAssertTrue(allowed.success, allowed.text.clipped(100))
        XCTAssertFalse(allowed.text.contains("Line on 2"))
        XCTAssertTrue(allowed.text.contains("[[T1]]"))
    }

    func testMultiPageReadsNeverMixAttachedEditions() async throws {
        let old = try pagedBook()
        var draft = old.record
        var book = try XCTUnwrap(draft.content.source)
        try book.transcribe(page: 1, recognized: nil, text: "Revised opening")
        draft.content = .source(book)
        let new = try library.save(draft, base: old.revision)
        let tools = try toolset(ContextRequest(selection: old.reference(page: 1), companions: [new.reference(page: 2)]))
        let fields = ["record": old.id.uuidString, "page": "1-2"]
        let ambiguous = try await call(tools, "read_passage", fields)
        XCTAssertFalse(ambiguous.success)
        XCTAssertTrue(ambiguous.text.contains("revision"))
        for item in [old, new] {
            var versioned = fields
            versioned["revision"] = item.revision
            let result = try await call(tools, "read_passage", versioned)
            XCTAssertTrue(result.success, result.text.clipped(200))
            XCTAssertEqual(result.text.contains("Revised opening"), item == new)
        }
        let index = await tools.citations
        XCTAssertEqual(try index.exact("[[T2]]").revision, old.revision)
        XCTAssertEqual(try index.exact("[[T3]]").revision, new.revision)
    }

    func testExclusionsFollowTheRevisionSuppliedToTheAgent() async throws {
        let hidden = try library.save(Record(title: "Private", content: .note(Note())))
        var block = Block(text: "Restricted quote", citations: [hidden.ref])
        var record = Record(title: "Reading", content: .note(Note(blocks: [block])))
        let first = try library.save(record)
        let blocked = ContextRequest(selection: first.reference(block: block.id, quote: block.text),
                                     excluded: [hidden.id], fullWorkspace: true)
        XCTAssertThrowsError(try toolset(blocked))
        block.citations = []
        block.text = "Unrelated work"
        record.content = .note(Note(blocks: [block]))
        let second = try library.save(record, base: first.revision)
        XCTAssertThrowsError(try toolset(blocked))
        let clean = ContextRequest(selection: second.reference(block: block.id, quote: block.text),
                                   excluded: [hidden.id], fullWorkspace: true)
        let extra = ContextRequest(additional: [second.id], excluded: [hidden.id])
        XCTAssertNoThrow(try toolset(extra))
        _ = try library.save(first.record, base: second.revision)
        XCTAssertThrowsError(try toolset(extra))
        let manifest = try clean.assemble(in: library, state: library.read())
        XCTAssertTrue(manifest.text.contains(block.text))
        XCTAssertFalse(manifest.text.contains("Restricted quote"))
        let read = try await call(toolset(clean), "read_passage", ["record": second.id.uuidString, "revision": second.revision])
        XCTAssertTrue(read.success)
        XCTAssertTrue(read.text.contains(block.text))
        XCTAssertFalse(read.text.contains("Restricted quote"))
    }

    func testExclusionsIncludeAttemptOriginsAnnotationRepliesAndProjectCitations() throws {
        let hidden = try library.save(Record(title: "Private", content: .note(Note())))
        let visible = try library.save(Record(title: "Public", content: .note(Note())))
        let derived: [Content] = [
            .exercise(Exercise(attempts: [.init(work: "Derived solution", source: hidden.ref)])),
            .annotation(Annotation(passage: visible.ref, answer: "Derived answer", reply: hidden.ref)),
            .project(Project(language: .manuscript, root: "main.tex", files: [:],
                             citations: [.init(source: hidden.ref, key: "paper", metadata: visible.ref)])),
            .project(Project(language: .manuscript, root: "main.tex", files: [:],
                             citations: [.init(source: visible.ref, key: "paper", metadata: hidden.ref)]))
        ]
        for content in derived {
            let record = Record(title: "Study", content: content)
            XCTAssertTrue(record.refers(to: [hidden.id]))
            XCTAssertFalse(record.refers(to: [UUID()]))
        }
    }

    func testDiscussionOmitsExcludedEvidenceAndReusesOneExchange() async throws {
        let hidden = try library.save(Record(title: "Omitted", content: .note(Note())))
        let secret = Turn(mode: .discuss, question: "Hidden question", answer: "HiddenReply", passage: hidden.ref, status: .finished)
        let visible = Turn(mode: .discuss, question: "Why?", answer: "One explanation.", status: .finished)
        var earlier = visible
        earlier.id = UUID()
        let chat = try library.save(Record(title: "Old discussion", content: .conversation(Dialogue(turns: [secret, earlier, visible]))))
        let derived = try library.save(Record(title: "Draft", content: .note(Note(blocks: [Block(text: "HiddenReply", citations: [hidden.ref])]))))
        let request = ContextRequest(chat: chat.id, excluded: [hidden.id], question: "HiddenReply", fullWorkspace: true)
        let manifest = try request.assemble(in: library, state: library.read())
        var index = CitationIndex()
        let history = manifest.discussion(chat, index: &index)
        XCTAssertFalse(history.contains("HiddenReply"))
        XCTAssertFalse(manifest.text.contains("HiddenReply"))
        XCTAssertEqual(history.components(separatedBy: "One explanation.").count, 2)
        XCTAssertEqual(index.links(in: "[[H1]]")?.first?.resolved?.block, visible.id)
        let tools = try toolset(request)
        for id in [derived.id, chat.id] {
            let reply = try await call(tools, "read_passage", ["record": id.uuidString])
            XCTAssertFalse(reply.success)
            XCTAssertFalse(reply.text.contains("HiddenReply"))
        }
    }

    func testSameChatExcerptRestrictsToolsAndShortReplyToSelectedMaterial() async throws {
        let first = Turn(mode: .discuss, question: "LineCount", answer: "Chosen clause. More detail.", status: .finished)
        let other = Turn(mode: .discuss, question: "Second", answer: "LineCount hidden", status: .finished)
        let chat = try library.save(Record(title: "Geometry", content: .conversation(Dialogue(turns: [first, other]))))
        let ref = chat.reference(block: first.id, quote: "Chosen clause.")
        let request = ContextRequest(selection: ref, chat: chat.id, fullWorkspace: true)
        let tools = try toolset(request)
        let read = try await call(tools, "read_passage", ["record": chat.id.uuidString])
        XCTAssertTrue(read.text.contains("Chosen clause"))
        XCTAssertFalse(read.text.contains("hidden"))
        let reply = PassageReply(library: library, source: ref, question: "Why?", goal: nil, options: AgentOptions(), excluded: [])
        let value = try reply.request()
        XCTAssertEqual(value.purpose, .answer)
        XCTAssertTrue(value.request.tools.isEmpty)
        XCTAssertEqual(value.request.input.count, 1)
        guard case .text(let text) = value.request.input.first else { return XCTFail("Expected text only") }
        XCTAssertTrue(text.contains("Chosen clause."))
        XCTAssertFalse(text.contains("hidden"))
        XCTAssertFalse(text.contains("More detail"))
        let blocked = PassageReply(library: library, source: ref, question: "Why?", goal: nil, options: AgentOptions(), excluded: [chat.id])
        XCTAssertThrowsError(try blocked.request())
    }

    func testOneExchangeDoesNotAuthorizeOtherTurnsInSearch() async throws {
        let first = Turn(mode: .discuss, question: "First", answer: "LineCount chosen", status: .finished)
        let next = Turn(mode: .discuss, question: "Later", answer: "LineCount other", status: .finished)
        let chat = try library.save(Record(title: "Geometry", content: .conversation(Dialogue(turns: [first, next]))))
        let tools = try toolset(ContextRequest(selection: chat.reference(block: first.id)))
        let matches = try await call(tools, "search_workspace", ["query": "LineCount", "literal": "yes"])
        XCTAssertFalse(matches.text.contains("LineCount other"))
        let read = try await call(tools, "read_passage", ["record": chat.id.uuidString])
        XCTAssertTrue(read.text.contains("LineCount chosen"))
        XCTAssertFalse(read.text.contains("LineCount other"))
    }
}
