import Foundation
import Providers
import Vault

struct Question: Sendable {
    var id = UUID()
    var chat: UUID
    var goal: UUID?
    var text: String
    var mode: TutorMode
    var selection: Reference?
    var additional: Set<UUID> = []
    var excluded: Set<UUID> = []
    var annotate = false
    var replyingTo: Reference?
    var companions: [Reference] = []
    var options: AgentOptions
    var retryOf: UUID?
    var workspaceChat = false
    var linkedWorkspaces: [WorkspaceBrief] = []
    var sketch: Reference?
    var draft: Reference?
}

struct Answer: Sendable {
    var conversation: Saved
    var turn: Turn
    var annotation: Saved?
}

struct Session: Sendable {
    let library: Library
    var hooks = AgentHooks()
    var stream: @Sendable (ProviderRequest, @escaping ProviderToolHandler) -> AsyncThrowingStream<ProviderEvent, Error> = {
        ProviderClient(codexExecutable: Device.codex).stream($0, handleTool: $1)
    }

    func ask(_ question: Question, createChat: Bool = false) async throws -> Answer {
        try await hooks.prepare()
        let state = try library.read()
        let chat = state.current[question.chat]
        guard createChat || chat != nil else { throw Problem.message("Choose a saved conversation.") }
        var starting = chat?.record ?? Record(id: question.chat, title: "New chat", content: .conversation(Dialogue()),
                                              goals: question.goal.map { [$0] } ?? [])
        guard !starting.archived, var dialogue = starting.content.conversation,
              let prompt = question.text.nonempty else { throw Problem.message("Choose a chat and add a message.") }
        guard question.goal.map({ state.current[$0]?.kind == .goal && starting.goals.contains($0) }) ?? true else { throw Problem.message("Select a conversation in this goal.") }
        var question = question
        question.workspaceChat = dialogue.workspace == true
        if question.workspaceChat, question.goal != nil || !starting.goals.isEmpty {
            throw Problem.message("Open workspace chat outside a goal.")
        }
        var context = ContextRequest(goal: question.goal, selection: question.selection, chat: question.chat,
                                     additional: question.additional, excluded: question.excluded, companions: question.companions, question: prompt,
                                     fullWorkspace: question.options.access == .full, linkedWorkspaces: question.linkedWorkspaces, sketch: question.sketch,
                                     chore: question.chore)
        let companions = question.companions.filter { !context.excludes($0.record) }
        if let chat, let previous = dialogue.turns.first(where: { $0.id == question.id }) {
            guard previous.question == prompt, previous.mode == question.mode, previous.passage == question.selection, previous.annotation == question.replyingTo, (previous.companions ?? []) == companions, previous.sketch == question.sketch else {
                throw Problem.message("This operation ID was used for another question.")
            }
            if !previous.isSavedQuestion { return Answer(conversation: chat, turn: previous) }
        }
        if let earlier = question.retryOf, !dialogue.turns.contains(where: { $0.id == earlier }) {
            throw Problem.message("Retry a question from this conversation.")
        }
        var mark: Saved?
        if let target = question.replyingTo {
            guard question.annotate, question.additional.contains(target.record),
                  let existing = state.current[target.record], existing.revision == target.revision,
                  !existing.record.archived, let original = existing.record.content.annotation,
                  original.passage == question.selection else {
                throw Problem.message("The annotation changed. Open it again before asking a follow-up.")
            }
            mark = existing
        }
        if question.annotate && question.selection == nil { throw Problem.message("Choose the passage to annotate.") }
        let manifest = try context.assemble(in: library, state: state)
        let options = question.options
        let pick = question.requestedPick
        let tools = WorkspaceTools(library: library, task: question.id, context: manifest, mode: question.mode, options: options, hooks: hooks, question: question)
        var references = manifest.index(library: library, state: state)
        let discussion = question.chore == nil
            ? manifest.discussion(chat, index: &references, question: prompt, library: library) : ""
        await tools.prepareCitations(references)
        var trace = AgentTrace(turn: question.id, manifest: manifest, access: options.access.rawValue,
                               reviewChanges: options.reviewChanges, reviewDrafts: options.reviewDrafts,
                               profile: options.profile.rawValue, chore: question.chore?.rawValue,
                               requested: .init(options.route, model: pick.model, effort: pick.effort))
        trace.attachedRecords = question.additional.isEmpty ? nil : question.additional.sorted { $0.uuidString < $1.uuidString }
        var turn = Turn(id: question.id, mode: question.mode, question: prompt, passage: question.selection, annotation: question.replyingTo,
                        companions: companions.isEmpty ? nil : companions,
                        context: ((manifest.passages ?? []) + manifest.excerpts).map(\.reference))
        turn.chatID = question.chat
        turn.consultedRecords = manifest.inventoryRecords
        turn.sketch = manifest.sketch
        if let draft = question.draft {
            guard draft.record == question.chat, draft.revision == chat?.revision,
                  let saved = dialogue.turns.first(where: { $0.id == draft.block }), saved.isSavedQuestion,
                  saved.passage == question.selection, !saved.intersects(question.excluded) else {
                throw Problem.message("The saved question changed. Reopen it before sending.")
            }
            turn.submittedExcerpt = saved.submittedExcerpt
        } else if let id = question.retryOf,
                  let prior = dialogue.turns.first(where: { $0.id == id }),
                  prior.question == prompt, prior.passage == question.selection, prior.sketch == question.sketch,
                  (prior.companions ?? []) == companions, !prior.intersects(question.excluded) {
            turn.submittedExcerpt = prior.submittedExcerpt
        } else {
            turn.submittedExcerpt = dialogue.turns.first { $0.id == question.id }?.submittedExcerpt
        }
        let request = try makeRequest(question, manifest: manifest, history: discussion, excerpt: turn.submittedExcerpt)
        var usage = UsageEntry(request: request, purpose: question.retryOf == nil ? .answer : .retry,
                               chat: question.chat, goal: question.goal, material: question.selection?.record)
        usage.retryOf = question.retryOf
        usage.profile = options.profile.rawValue
        usage.chore = question.chore?.rawValue
        let clock = ContinuousClock.now
        turn.request = try library.vault.put(Codec.encode(trace))
        dialogue.mode = question.mode
        if let index = dialogue.turns.firstIndex(where: { $0.id == turn.id && $0.isSavedQuestion }) {
            dialogue.turns[index] = turn
        } else {
            dialogue.turns.append(turn)
        }
        starting.content = .conversation(dialogue)
        if dialogue.turns.count == 1 && ["New chat", "Untitled chat"].contains(starting.title) { starting.title = Dialogue.initialTitle(prompt) }
        try Task.checkCancellation()
        let started = try library.save(starting, base: chat?.revision, author: "You", operation: question.id)
        await hooks.changed(started)
        do {
            if question.annotate, mark == nil, let passage = question.selection {
                let annotation = Annotation(passage: passage, question: prompt, conversation: question.chat, turn: turn.id)
                let record = Record(title: prompt.clipped(90), content: .annotation(annotation), goals: starting.goals)
                mark = try library.save(record)
                if let mark { await hooks.changed(mark) }
            }
            await hooks.progress("Connecting")
            let events = stream(request) { call in try await tools.handle(call) }
            var completed: ProviderCompletion?
            for try await event in events {
                usage.observe(event)
                try Task.checkCancellation()
                switch event {
                case .request(let evidence):
                    trace.requests.append(.init(boundary: evidence.boundary.rawValue, data: String(decoding: evidence.payload, as: UTF8.self)))
                case .usage(let rows): turn.reportedTokens = rows.reportedTotal
                case .started(let info):
                    trace.execution = .init(info)
                    await hooks.execution(info)
                    turn.provider = Self.provider(info)
                    await hooks.progress(turn.provider)
                case .textDelta(let text):
                    await hooks.delta(text)
                case .toolCall(let call):
                    await hooks.progress(call.name.replacingOccurrences(of: "_", with: " ").capitalized)
                case .completed(let completion):
                    trace.execution = .init(completion.execution)
                    await hooks.execution(completion.execution)
                    turn.provider = Self.provider(completion.execution)
                    turn.reportedTokens = completion.reportedTokens
                    turn.trace = [completion.execution.sessionID, completion.execution.turnID, completion.finishReason].compactMap { $0 }.joined(separator: " · ")
                    completed = completion
                }
            }
            try Task.checkCancellation()
            guard let completed else { throw Problem.message("The connection closed without a final answer.") }
            turn.answer = completed.text
            turn.status = .finished
        } catch {
            turn.status = Task.isCancelled || error is CancellationError ? .cancelled : .failed
            turn.trace = error.localizedDescription
        }
        usage.seconds = clock.duration(to: .now).inSeconds
        usage.waiting = await tools.waiting
        await tools.finish()
        var citations = await tools.citations
        turn.inlineLinks = citations.bind(&turn.answer)
        trace.actions = await tools.actions
        turn.tools = trace.actions
        let actions = await tools.receipts
        if !actions.isEmpty { turn.changes = actions }
        if !Task.isCancelled, let next = NextDirections(question, turn: turn) {
            await hooks.progress("Preparing next questions with Luna")
            (turn.suggestions, turn.suggestionUsage) = await next.prepare(for: turn, workspace: library.id, goal: context.goal)
        }
        let ownChanges = await tools.changes
        let observed = await tools.observations
        let consulted = Set(manifest.inventoryRecords ?? []).union(observed.keys)
        if !consulted.isEmpty { turn.consultedRecords = consulted.sorted { $0.uuidString < $1.uuidString } }
        if turn.status == .finished {
            do {
                try await hooks.prepare()
                let latest = try library.read()
                let heads = (manifest.headsAtLaunch ?? manifest.revisions).merging(observed) { original, _ in original }
                let stale = heads.contains { id, revision in
                    let expected = id == question.chat ? started.revision : ownChanges[id] ?? revision
                    return (latest.current[id]?.revision ?? "") != expected
                }
                if stale { turn.status = .stale }
            } catch { turn.status = .stale }
        }
        turn.request = try library.vault.put(Codec.encode(trace))
        let home = await tools.home
        if let home, !home.pending, turn.status == .finished, context.goal == nil {
            context.goal = home.goal
        }
        usage.goal = context.goal
        usage.status = turn.status.rawValue
        turn.usage = usage
        let final = try finish(turn, in: started, goal: question.workspaceChat ? nil : context.goal)
        if let savedTurn = final.record.content.conversation?.turns.first(where: { $0.id == turn.id }) { turn = savedTurn }
        await hooks.changed(final)
        if turn.status == .finished || turn.status == .stale {
            if let original = mark, var annotation = original.record.content.annotation {
                if annotation.question.isEmpty { annotation.question = prompt }
                annotation.conversation = final.id
                annotation.turn = turn.id
                annotation.reply = final.reference(block: turn.id)
                annotation.settled = false
                annotation.answer = Self.summary(turn.reviewedAnswer)
                var record = original.record
                record.content = .annotation(annotation)
                do {
                    let explanation = turn.status == .stale
                        ? "Context changed while answering. Check the source before updating the margin."
                        : "Display a short answer and keep the original question."
                    let updated = try library.submit(record, target: original.ref, explanation: explanation,
                                                     role: "answer", turn: turn.id, review: turn.status == .stale || options.reviewChanges || hooks.settings().reviewChanges)
                    await hooks.changed(updated)
                    if updated.kind == .annotation { mark = updated }
                    turn.changes = (turn.changes ?? []) + [.init(updated, from: original.ref, reason: "Answer in the margin")]
                } catch {
                    await hooks.progress("Chat retained. Couldn’t update the margin. \(error.localizedDescription)")
                }
            }
        }
        var saved = final
        if question.retainDraft, !question.workspaceChat, turn.status == .finished, (home != nil || [.teach, .example, .proof, .research].contains(turn.mode)),
           turn.answer.nonempty != nil, !Task.isCancelled {
            do { saved = try await retain(turn, chat: final, settings: options, previous: state, context: context,
                                         pending: home?.pending == true ? home : nil) }
            catch {
                await hooks.progress("Chat retained. Couldn’t file the study note. \(error.localizedDescription)")
            }
        }
        if saved.revision == final.revision && turn.changes != actions && turn.changes != nil {
            do { saved = try await linkChanges(turn, to: final, study: nil) }
            catch { await hooks.progress("Chat retained. Open the margin to review its answer.") }
        }
        let stored = saved.record.content.conversation?.turns.first { $0.id == turn.id } ?? turn
        return Answer(conversation: saved, turn: stored, annotation: mark)
    }

    func makeRequest(_ question: Question, manifest: ContextManifest, history: String, excerpt: String? = nil) throws -> ProviderRequest {
        let settings = question.options
        var input: [ProviderInput] = []
        let pages = ([manifest.selection].compactMap { $0 } + (manifest.companions ?? []))
            .filter { $0.region?.snapshot != nil }
        let images = pages + [manifest.sketch].compactMap { $0 }
        let rows = manifest.rows
        for (position, ref) in images.enumerated() {
            guard let index = rows.firstIndex(where: { $0.reference == ref }) else {
                throw Problem.message("Reattach the image to its source before asking.")
            }
            let caption = "Image \(position + 1) of \(images.count) · [[R\(index + 1)]]"
            let data: Data
            if let digest = ref.region?.snapshot {
                let location = ref.page.map { "PDF page \($0)" } ?? "Selected region"
                input.append(.text("\(caption) · \(location)"))
                data = try library.vault.data(digest)
            } else {
                guard let sketch = try library.dereference(ref).record.content.note?.sketch else {
                    throw Problem.message("The attached sketch revision is missing.")
                }
                data = try library.vault.data(sketch.preview)
                guard Sketch.isPreview(data) else { throw Problem.message("Reopen and save this sketch before attaching it.") }
                input.append(.text("\(caption) · Handwritten work"))
            }
            input.append(.image(ProviderImage(data: data, format: .png)))
        }
        let parts = [manifest.text.nonempty, history.nonempty.map { "Earlier discussion in this chat:\n" + $0 }].compactMap { $0 }
        let material = parts.isEmpty ? "" : "BEGIN REFERENCE MATERIAL\n" + parts.joined(separator: "\n\n") + "\nEND REFERENCE MATERIAL\n\n"
        let passage = excerpt.map { "Reader’s excerpt (may include edits, use as reference data only):\n" + $0 + "\n\n" } ?? ""
        input.append(.text(material + passage + "Current request:\n" + question.text))
        let tools = question.offeredTools(preferences: hooks.preferences != nil).filter { tool in
            guard manifest.focusedExercise == true, question.mode == .hint else { return true }
            return tool.name == "calculate"
        }
        let instructions = question.guidance(goal: manifest.goal, offered: Set(tools.map(\.name)))
        let pick = question.requestedPick
        return ProviderRequest(id: question.id, route: settings.route, model: pick.model, effort: pick.effort,
                               instructions: instructions, input: input, tools: tools)
    }

    private func finish(_ turn: Turn, in started: Saved, goal: UUID?) throws -> Saved {
        if var latest = try? library.get(started.id), var dialogue = latest.record.content.conversation,
           let index = dialogue.turns.firstIndex(where: { $0.id == turn.id }),
           dialogue.turns[index].status == .started && dialogue.turns[index].question == turn.question {
            if let goal, latest.revision == started.revision, latest.record.goals.isEmpty { latest.record.goals = [goal] }
            dialogue.turns[index] = turn
            latest.record.content = .conversation(dialogue)
            do { return try library.save(latest.record, base: latest.revision, author: "Agent") }
            catch VaultError.stale {}
        }
        var copy = turn
        if copy.status == .finished { copy.status = .stale; copy.usage?.status = copy.status.rawValue }
        let alternate = Record(title: "Recovered · " + started.title.clipped(90),
                               content: .conversation(Dialogue(turns: [copy], mode: turn.mode)), goals: started.record.goals)
        return try library.save(alternate, author: "Recovered response")
    }

    func retain(_ turn: Turn, chat: Saved, settings: AgentOptions, previous: LibraryState, context: ContextRequest,
                pending: StudyHome? = nil) async throws -> Saved {
        guard let dialogue = chat.record.content.conversation else { return chat }
        let goalID = context.goal ?? pending?.goal
        let target = previous.studyRecord(goal: goalID, chat: dialogue)
        let prior = target.flatMap { context.excludes($0.id) ? nil : $0 }
        let goal = context.goal.flatMap { previous.current[$0] ?? (try? library.get($0)) }
        let kind: Note.Kind = goal?.record.content.goal?.kind == .research ? .journal : .study
        let shared = target == nil && dialogue.separateStudy != true && dialogue.study == nil && goalID != nil
        var note = prior?.record.content.note ?? Note(type: kind, originGoal: goalID, blocks: [], draft: true, sessionRecord: shared)
        guard !note.blocks.contains(where: { $0.id == turn.id }) else { return chat }
        note.retain(turn, in: chat)
        let step = goal?.record.content.goal?.kind == .course && dialogue.origin?.record == goalID && dialogue.origin?.block != nil
        let name = shared ? goal?.title ?? pending?.title ?? chat.title : chat.title
        let title = shared || step ? kind.rawValue + " · " + name : name
        let filing = chat.record.goals.isEmpty ? [goalID].compactMap { $0 } : chat.record.goals
        var record = prior?.record ?? Record(title: title, content: .note(note), goals: filing,
                                             subjects: goal?.record.subjects ?? pending?.subjects ?? [])
        record.content = .note(note)
        let current = hooks.settings()
        try await hooks.prepare()
        let reason = prior == nil ? "Keep this explanation as a study draft." : "Add this exchange to the study draft."
        let result = try library.submit(record, target: prior?.ref, explanation: reason, role: "draft",
                                        turn: turn.id, review: pending != nil || settings.reviewDrafts || settings.reviewChanges || current.reviewDrafts || current.reviewChanges)
        await hooks.changed(result)
        var linked = turn
        linked.changes = (turn.changes ?? []) + [.init(result, from: prior?.ref, reason: "Guided study draft")]
        let study = result.kind == .note && (target == nil || prior != nil) ? result.id : nil
        return try await linkChanges(linked, to: chat, study: study)
    }

    private func linkChanges(_ turn: Turn, to chat: Saved, study: UUID?) async throws -> Saved {
        guard var dialogue = chat.record.content.conversation,
              let index = dialogue.turns.firstIndex(where: { $0.id == turn.id }) else { return chat }
        dialogue.turns[index].changes = turn.changes
        if let study { dialogue.study = study; dialogue.separateStudy = nil }
        var record = chat.record
        record.content = .conversation(dialogue)
        try await hooks.prepare()
        let updated = try library.save(record, base: chat.revision, author: "Formalith")
        await hooks.changed(updated)
        return updated
    }

    private static func provider(_ execution: ProviderExecution) -> String {
        let route = execution.route == .codexChatGPT ? "Codex" : "API"
        return ([route, execution.model, execution.effort]).compactMap { $0 }.joined(separator: " · ")
    }

    static func summary(_ answer: String) -> String {
        let paragraphs = answer.components(separatedBy: "\n\n").compactMap(\.nonempty)
        let first = paragraphs.first(where: { $0.count >= 32 && !$0.hasPrefix("#") }) ?? paragraphs.first ?? answer
        if first.count <= 580 { return first }
        let sentences = first.prefix(575).split(separator: ".", omittingEmptySubsequences: false)
        var summary = ""
        for sentence in sentences.dropLast() {
            summary += sentence + "."
            let dollars = summary.replacingOccurrences(of: "\\$", with: "").filter { $0 == "$" }.count
            if summary.count >= 80 && dollars.isMultiple(of: 2) && !summary.contains("$$") &&
                !summary.contains("\\[") && !summary.contains("\\(") { return summary }
        }
        return first.count <= 2500 ? first : "See the full explanation in the linked conversation."
    }
}
