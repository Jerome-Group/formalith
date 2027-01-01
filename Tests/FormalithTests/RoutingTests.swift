import Foundation
import Providers
import XCTest
@testable import Formalith

final class RoutingTests: XCTestCase {
    private let filing = "Under Algebra, create exactly one subfield named Groups. File the existing Multiplication on cosets goal there. Set the display label of the existing note to Conjugation. Preserve its full title and text. Make no other changes."
    private let lesson = #"Why can I change $a$ to $ah$ when defining $(aH)(bH)=abH$? Use Lemma 2.1 from this passage. Show the cancellation and stop before the converse. Keep it under 135 words."#
    private let worked = #"""
    If $h\in H$, then $ah$ is another representative of $aH$, since $hH=H$. To see why it gives the same product with $bH$, write
    $$
    (ah)b=ab(b^{-1}hb),
    $$
    because the adjacent $bb^{-1}$ on the right cancels.

    By Lemma 2.1 [[R1]], normality of $H$ gives $b^{-1}hb\in H$. Thus $(b^{-1}hb)H=H$, so
    $$
    ((ah)b)H=ab(b^{-1}hb)H=abH.
    $$
    Changing $a$ to $ah$ therefore leaves the product coset unchanged.
    """#

    private func question(_ text: String, mode: TutorMode = .discuss, workspace: Bool = true) -> Question {
        Question(chat: UUID(), text: text, mode: mode, options: AgentOptions(access: .full, profile: .deep, refineDirections: true),
                 workspaceChat: workspace)
    }

    func testGroupRelatedChecksOnlyWhenOfferingTheCalculator() throws {
        let q = question("Verify both components of this vector.", mode: .teach, workspace: false)
        let calculator = try XCTUnwrap(q.offeredTools(preferences: false).first { $0.name == "calculate" })
        XCTAssertTrue(calculator.description.contains("list"))
        XCTAssertTrue(q.guidance(goal: nil, offered: ["calculate"]).contains("one calculation"))
        XCTAssertFalse(q.guidance(goal: nil, offered: ["read_passage"]).contains("one calculation"))
        let hint = question("Give a hint", mode: .hint, workspace: false)
        XCTAssertFalse(hint.guidance(goal: nil, offered: ["calculate"]).contains("one calculation"))
    }

    func testTiersChangeMathOnlyAndExplicitChoiceTakesPrecedence() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(MathProfile.read(defaults), .balanced)
        XCTAssertEqual(MathProfile.balanced.model, ProviderChoice.codexPreference.model)
        XCTAssertEqual(MathProfile.balanced.effort, ProviderChoice.codexPreference.effort)
        for (profile, name) in [(MathProfile.light, "gpt-6-luna"), (.balanced, "gpt-6.2-sol"), (.deep, "gpt-6.3-astra")] {
            var q = question(filing)
            defaults.set(profile.rawValue, forKey: MathProfile.key)
            q.options.profile = MathProfile.read(defaults)
            XCTAssertEqual(q.chore, .filing)
            XCTAssertEqual(q.requestedPick, MathProfile.routine)
            q.text += " Prove the formula and save it in the note."
            XCTAssertNil(q.chore)
            let active = q.requestedPick.effective(in: [], route: .codexChatGPT)
            XCTAssertEqual(active.model, name)
            XCTAssertEqual(active.effort, profile == .light ? "max" : "medium")
            q.options.model = "pinned"
            XCTAssertEqual(q.requestedPick.model, "pinned")
            q.text = filing
            XCTAssertEqual(q.requestedPick, MathProfile.routine)
            q.options.applyModels(workspace: UUID(), chat: nil, project: nil, goal: nil, model: "override", effort: "high")
            XCTAssertEqual(q.requestedPick, ModelPick(model: "override", effort: "high"))
            q.options.route = .openAICompatible(.openAI)
            q.options.explicitRequest = false
            XCTAssertEqual(q.requestedPick.model, "override")
        }
    }

    func testOnlyExplicitHousekeepingDropsTheMathContext() throws {
        let settings = question("Set the chat font to 14")
        XCTAssertEqual(settings.chore, .settings)
        XCTAssertEqual(question("Turn off automatic LaTeX builds").chore, .settings)
        XCTAssertEqual(question("Enable auto compile").chore, .settings)
        XCTAssertEqual(question("Turn off the sketch grid on this Mac.").chore, .settings)
        XCTAssertEqual(question("Disable local code completions.").chore, .settings)
        XCTAssertEqual(question("Enable local code completions and turn off the sketch grid.").chore, .settings)
        XCTAssertNil(question("Enable code completions and write Python code.").chore)
        XCTAssertEqual(Set(settings.offeredTools(preferences: true).map(\.name)), WorkspaceTools.settingsTools)
        XCTAssertTrue(settings.offeredTools(preferences: false).isEmpty)
        for prompt in ["Create a subject called Algebra and explain Lagrange’s theorem", "Create a goal about groups",
                       "Set math profile to Deep then solve the exercise", "Save a note deriving the result",
                       "File the goal and teach me the next step", "Rename the note, work through the calculation",
                       "Create a subfield, walk me through the idea", "Set the font to 13 and sketch a diagram", "Write a proof", "Rename it", "What does this mean?"] {
            XCTAssertNil(question(prompt).chore, prompt)
        }
        var q = question(filing)
        q.selection = Reference(record: UUID(), revision: "known")
        XCTAssertNil(q.chore)
        q.selection = nil
        q.mode = .teach
        XCTAssertNil(q.chore)
        q.mode = .discuss
        q.options.access = .scoped
        XCTAssertNil(q.chore)
        XCTAssertNil(question(filing, workspace: false).chore)
    }

    func testCitingTheOpenPageDoesNotAdvertiseWorkspaceWrites() {
        func tools(_ text: String) -> Set<String> {
            var request = question(text, mode: .teach, workspace: false)
            request.selection = Reference(record: UUID(), revision: "edition", page: 14)
            return Set(request.offeredTools(preferences: false).map(\.name))
        }
        let reading: Set<String> = ["read_passage", "search_workspace", "calculate"]
        XCTAssertEqual(tools("Start with why it matters. Explain the examples and any exercises. Link each key claim to its page."), reading)
        XCTAssertEqual(tools("Show the proof and link back to the problem."), reading)
        XCTAssertEqual(tools("Check the assumptions and link the relevant pages."), reading)
        XCTAssertEqual(tools("Explain the derivation before the exercise bank."), reading)
        XCTAssertEqual(tools("Work every example or exercise through to its result. Link each page."), reading)
        XCTAssertEqual(tools("Explain every exercise on the slide."), reading)
        XCTAssertEqual(tools("Explain why the method works. Account for each page by number, with links to the pages. Define unfamiliar terms and work every example or exercise through to its result."), reading)
        XCTAssertTrue(tools("Link each page to the matching reading on my plan.").contains("organize_study"))
        XCTAssertTrue(tools("Save every exercise on this page.").contains("save_exercise"))
        XCTAssertTrue(tools("Work every example or exercise, then add it to my plan.").contains("organize_study"))
        XCTAssertTrue(tools("Link each result to its page and save one note.").contains("save_note"))
        XCTAssertTrue(tools("Explain the idea and give me two new exercises.").contains("save_exercise"))
        XCTAssertTrue(tools("Link the two records. Add a reading to my plan.").contains("organize_study"))
        XCTAssertTrue(tools("Link this assumption to the proof as a dependency.").contains("bind_premise"))
        XCTAssertTrue(tools("Link back to the problem as a premise.").contains("bind_premise"))
        XCTAssertTrue(tools("Start with a Python notebook and run the code.").contains("run_project"))
    }

    func testToolsMatchTheRequestAndStillRespectConsent() {
        func offers(_ text: String, _ mode: TutorMode = .teach) -> Set<String> {
            Set(question(text, mode: mode, workspace: false).offeredTools(preferences: false).map(\.name))
        }
        var selected = question("Write an outline of this proof. Link to the exercise.", mode: .teach, workspace: false)
        selected.selection = Reference(record: UUID(), revision: "test")
        XCTAssertEqual(Set(selected.offeredTools(preferences: false).map(\.name)), ["search_workspace", "read_passage", "calculate"])
        selected.text += " Save the outline in a note."
        XCTAssertTrue(selected.offeredTools(preferences: false).map(\.name).contains("save_note"))
        XCTAssertEqual(offers(lesson), ["search_workspace", "read_passage", "calculate"])
        XCTAssertEqual(offers("Only a hint", .hint), ["search_workspace", "read_passage"])
        XCTAssertEqual(offers("Save one note about the lemma. No other changes."), ["search_workspace", "read_passage", "save_note"])
        XCTAssertTrue(offers("Save my plan and add a note about it").isSuperset(of: ["organize_study", "save_note"]))
        XCTAssertTrue(offers("Write a Lean file to check this. Then run it.").isSuperset(of: ["create_project", "run_project"]))
        XCTAssertFalse(offers("No notes. Explain it and give me a plan.").contains("save_note"))
    }

    func testOptionalFollowUpNeverSendsToolsOrRunsOnHintsAndAPIAccounts() throws {
        var q = question(lesson, mode: .teach, workspace: false)
        var turn = Turn(mode: .teach, question: lesson, answer: worked, status: .finished)
        let request = try XCTUnwrap(NextDirections(q, turn: turn)?.request)
        XCTAssertTrue(request.tools.isEmpty)
        XCTAssertEqual(request.route, .codexChatGPT)
        XCTAssertEqual(request.model, MathProfile.routine.model)
        XCTAssertEqual(request.effort, "low")
        XCTAssertFalse(String(describing: request.input).contains("[[R1]]"))
        turn.question = "Give me one small hint, no final answer."
        XCTAssertTrue(turn.isHint)
        XCTAssertNil(NextDirections(q, turn: turn))
        XCTAssertFalse(question(turn.question, mode: .discuss).allowsTool("save_note"))
        turn.question = lesson
        q.options.refineDirections = false
        XCTAssertNil(NextDirections(q, turn: turn))
        q.options.refineDirections = true
        q.options.route = .openAICompatible(.openAI)
        XCTAssertNil(NextDirections(q, turn: turn))
        q.options.route = .codexChatGPT
        turn.mode = .hint
        XCTAssertNil(NextDirections(q, turn: turn))
        turn.mode = .teach
        turn.status = .failed
        XCTAssertNil(NextDirections(q, turn: turn))
        XCTAssertNil(NextDirections.read("A title\nand nothing else"))
        XCTAssertEqual(request.outputSchema?["required"].array?.count, 5)
        let reply = #"{"title":"Changing representatives","tabQuestion":"Explain the cancellation.","inference":"What cancels?","example":"Which factor is in H?","practice":"What if H is small?"}"#
        XCTAssertNil(NextDirections.read(reply.replacingOccurrences(of: "What cancels?", with: "Which factor is in H?")))
        XCTAssertEqual(NextDirections.read(reply)?.directions.count, 3)
        let longQuestion = String(repeating: "Give the exact argument. ", count: 19) + "Where did we use normality?"
        let detailed = reply.replacingOccurrences(of: "Explain the cancellation.", with: longQuestion)
        XCTAssertEqual(NextDirections.read(detailed)?.draft, longQuestion)
        XCTAssertNil(NextDirections.read(reply.replacingOccurrences(of: "What cancels?", with: longQuestion)))
        XCTAssertNil(NextDirections.read(reply.replacingOccurrences(of: "Explain the cancellation.", with: longQuestion + longQuestion)))
    }

    @MainActor
    func testOptionalLiveWorkspaceSetting() async throws {
        guard ProcessInfo.processInfo.environment["FORMALITH_SETTINGS_LIVE_TEST"] == "1" else {
            throw XCTSkip("Set FORMALITH_SETTINGS_LIVE_TEST=1 to ask Codex for two isolated preference changes.")
        }
        let suite = "Formalith-Review-" + UUID().uuidString
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let library = try Library(folder, create: true)
        let prefs = StudyPreferences(defaults: defaults)
        let chat = try library.save(Record(title: "Workspace chat", content: .conversation(Dialogue(workspace: true))))
        for approve in [false, true] {
            var request = question("Turn off the sketch grid on this Mac.")
            request.chat = chat.id
            guard request.chore == .settings else { return XCTFail("A standalone setting change used the math route.") }
            let session = Session(library: library, hooks: AgentHooks(approve: { addition in
                approve && addition.grant.path == "Sketch grid · true → false" && addition.title == "All workspaces on this Mac"
            }, preferences: prefs, settings: { AgentOptions() }))
            let reply = try await session.ask(request).turn
            XCTAssertEqual(reply.status, .finished)
            XCTAssertEqual(reply.usage?.model, MathProfile.routine.model)
            XCTAssertEqual(reply.usage?.effort, MathProfile.routine.effort)
            let decisions = reply.tools.filter {
                $0.hasPrefix("Allowed · Change app setting ") || $0.hasPrefix("Skipped · Change app setting ")
            }
            XCTAssertEqual(decisions.count, 1)
            XCTAssertEqual(decisions.first?.hasPrefix(approve ? "Allowed" : "Skipped"), true)
            XCTAssertEqual(prefs.value(.grid), approve ? "false" : "true")
            let next = StudyPreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
            XCTAssertEqual(next.value(.grid), prefs.value(.grid))
            XCTAssertEqual(try library.read().current.count, 1)
        }
    }

    func testOptionalLiveLunaDirections() async throws {
        guard ProcessInfo.processInfo.environment["FORMALITH_DIRECTIONS_LIVE_TEST"] == "1" else {
            throw XCTSkip("Set FORMALITH_DIRECTIONS_LIVE_TEST=1 to send a synthetic example to Codex.")
        }
        let q = question(lesson, mode: .teach, workspace: false)
        let turn = Turn(mode: .teach, question: lesson, answer: worked, status: .finished)
        let next = try XCTUnwrap(NextDirections(q, turn: turn))
        let reply = try await ShortResponse(request: next.request, workspace: UUID(), purpose: .prediction).complete()
        XCTAssertEqual(reply.execution.model, "gpt-6-luna")
        let value = try XCTUnwrap(NextDirections.read(reply.text), reply.text)
        XCTAssertTrue(value.valid)
    }
}
