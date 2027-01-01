import Foundation
import SwiftUI

struct AnswerClock {
    let task: UUID
    let requested: ModelPick
    var execution: ModelPick?
    let start = ContinuousClock.now
    var pause: ContinuousClock.Instant?
    var waited = 0.0

    mutating func resume() {
        if let pause { waited += pause.duration(to: .now).inSeconds }
        pause = nil
    }

    var label: String {
        let now = ContinuousClock.now
        let elapsed = start.duration(to: now).inSeconds
        let active = max(0, elapsed - waited - (pause?.duration(to: now).inSeconds ?? 0))
        return "\(Int(elapsed))s elapsed · \(Int(active))s active" + (pause == nil ? "" : " · Approval")
    }
}

extension Desk {
    func workspaceChat(draft: String? = nil) {
        attempt {
            try flush()
            let existing = state.records(.conversation).first { $0.record.content.conversation?.workspace == true }
            let chat = try existing ?? add(Record(title: "Workspace chat", content: .conversation(Dialogue(workspace: true))), navigate: false)
            chooseChat(chat, expanded: true)
            if let draft, !draft.isEmpty {
                composer += (composer.trimmed.isEmpty ? "" : "\n\n") + draft
            }
        }
    }

    func restoreFailedQuestion(_ question: Question, prepared: Turn?) {
        guard activeChat == question.chat, composer.isEmpty, attachment == nil, sketch == nil, drawing == nil,
              extraContext.isEmpty, excludedContext.isEmpty, readAlong.isEmpty, preparedQuestion == nil else { return }
        composer = question.text
        mode = question.mode
        sketch = question.sketch
        extraContext = question.additional
        excludedContext = question.excluded
        access = question.options.access
        attachment = question.selection
        replyingTo = question.replyingTo
        readAlong = question.companions
        retryOf = question.retryOf
        preparedQuestion = prepared
    }

    func preparePractice(_ id: UUID, attempt: UUID? = nil) throws {
        try flush()
        guard let item = state.current[id], !item.record.archived, item.kind == .exercise,
              state.waiting[id] == nil, state.conflicts[id] == nil else {
            throw Problem.message("Open the current exercise before asking.")
        }
        let target = try CourseDiscussion.practice(item, goal: goal, in: state)
        if let target {
            switchChat(target.existing?.id, in: goal, pending: target.existing == nil ? target.record : nil)
        }
        let untouchedOpening = target.map { discussion in
            let reading = discussion.reading
            return attachment == reading.passage && readAlong == reading.companions &&
                (composer.isEmpty || composer == discussion.opening)
        } ?? false
        guard ((composer.trimmed.isEmpty && attachment == nil && readAlong.isEmpty) || untouchedOpening),
              preparedQuestion == nil, retryOf == nil, replyingTo == nil,
              extraContext.isEmpty, drawing == nil, sketch == nil else {
            focusAgent()
            throw Problem.message("Finish or clear the draft in this chat before asking about the exercise.")
        }
        guard !excludedContext.contains(id), !item.record.refers(to: excludedContext) else {
            throw Problem.message("The exercise or its reading is excluded. Check Context before asking.")
        }
        let question = try store().practiceQuestion(item, attempt: attempt)
        askAbout(question.selection, question.prompt, mode: question.mode)
        readAlong = question.images
    }

    func readingsForMessage(_ material: Reference?) throws -> [Reference] {
        guard attachment == nil, readAlong.isEmpty, let material, material == openMaterial,
              let item = state.current[material.record], item.kind == .exercise else { return visibleReadings }
        return try store().practiceQuestion(item, attempt: material.block).images
    }

    func prepareAssignment(_ entry: CourseReading, goal: UUID, step: UUID) throws {
        try flush()
        let discussion = try CourseDiscussion(goal: goal, step: step, in: state)
        let turns = discussion.record.content.conversation?.turns ?? []
        guard discussion.step.assignments?.contains(entry) == true, let part = entry.part(after: turns, in: state) else {
            throw Problem.message("Check the reading list and its edition before starting this section.")
        }
        let saved = try discussion.existing ?? add(discussion.record, navigate: false)
        panel = nil
        visit(.item(saved.id), goal: goal)
        focusAgent()
        let restored = discussion.reading
        let empty = composer.trimmed.isEmpty && attachment == nil && readAlong.isEmpty
        let opening = attachment == restored.passage && readAlong == restored.companions &&
            (composer.isEmpty || composer == discussion.opening)
        guard empty || opening, turns.last?.isSavedQuestion != true, preparedQuestion == nil, retryOf == nil,
              replyingTo == nil, extraContext.isEmpty, drawing == nil, sketch == nil, activity[saved.id] == nil else {
            throw Problem.message("Finish or clear the current question before choosing a reading.")
        }
        guard !excludedContext.contains(entry.start.record) else {
            throw Problem.message("This reading is excluded. Check Context before attaching it.")
        }
        let material = try store().assignedReading(part)
        guard let first = material.passage else { throw Problem.message("Choose an available reading.") }
        askAbout(first, part.question, mode: .teach)
        readAlong = material.companions
        openReference(first)
    }

    func openCourseChat(_ goal: UUID, step: UUID) {
        attempt {
            try flush()
            let discussion = try CourseDiscussion(goal: goal, step: step, in: state)
            let saved = try discussion.existing ?? add(discussion.record, navigate: false)
            panel = nil
            visit(.item(saved.id), goal: goal)
            let untouched = composer.isEmpty && attachment == nil && sketch == nil && drawing == nil &&
                replyingTo == nil && retryOf == nil && extraContext.isEmpty && readAlong.isEmpty
            if untouched, activity[saved.id] == nil {
                let reading = discussion.reading
                if let passage = reading.passage, reading.references.allSatisfy({ !excludedContext.contains($0.record) && state.available($0) }) {
                    attachment = passage
                    readAlong = reading.companions
                }
                if saved.record.content.conversation?.turns.isEmpty == true {
                    mode = .teach
                    composer = discussion.opening
                }
            }
            if let ref = attachment, state.available(ref), !excludedContext.contains(ref.record),
               state.current[ref.record]?.kind == .source {
                openReference(ref)
            }
            focusAgent()
        }
    }

    func newChat(expanded: Bool = false) {
        attempt {
            try flush()
            let record = try Record.make(kind: .conversation, title: "New chat", goal: goal)
            let item = try add(record, navigate: false)
            chooseChat(item, expanded: expanded || selected?.kind == .conversation)
        }
    }

    func continueDiscussion(_ turn: Turn) {
        attempt {
            try flush()
            guard let chat, chat.record.content.conversation?.turns.contains(turn) == true else {
                throw Problem.message("Reopen the reply before starting another discussion.")
            }
            explore(chat.reference(block: turn.id), question: "")
        }
    }

    func explore(_ ref: Reference, question: String, mode: TutorMode = .discuss) {
        attempt {
            try flush()
            let source = try store().dereference(ref)
            guard source.contains(ref), !excludedContext.contains(ref.record), !source.record.refers(to: excludedContext) else {
                throw Problem.message("This passage is unavailable or excluded. Choose the passage again.")
            }
            let scope = access, exclusions = excludedContext
            var record = try Record.make(kind: .conversation, title: "Explore · " + source.title.clipped(55), goal: goal)
            record.content = .conversation(Dialogue(origin: ref, mode: mode))
            let created = try add(record, navigate: false)
            visit(.item(created.id), goal: goal)
            access = scope
            excludedContext = exclusions
            askAbout(ref, question, mode: mode)
        }
    }

    func chooseChat(_ item: Saved, expanded: Bool) {
        if expanded || item.record.content.conversation?.workspace == true { visit(.item(item.id)) }
        else {
            switchChat(item.id, in: goal)
            inspect = true
            inspector = .chat
        }
        focusAgent()
    }

    func chooseStudy(_ note: UUID?, separate: Bool = false) {
        if chat == nil { newChat() }
        guard let chat, activity[chat.id] == nil else { return }
        mutate(chat.id) { record in
            guard case .conversation(var value) = record.content else { return }
            value.study = note
            value.separateStudy = separate ? true : nil
            record.content = .conversation(value)
        }
    }

    func send(annotate: Bool, override: String? = nil) {
        guard let text = (override ?? composer).nonempty else { return }
        attempt {
            try flush()
            guard drawing == nil else { throw Problem.message("Finish or cancel the sketch before sending.") }
            if let sketch, excludedContext.contains(sketch.record) {
                throw Problem.message("Remove the excluded sketch before sending.")
            }
            let remote = connectedSpace != nil
            if remote {
                guard let workspace = connectedSpace else { throw HostFailure.offline }
                _ = try link.online(workspace.id)
                guard link.model != nil else { throw HostFailure.account }
                guard linkedWorkspaces.isEmpty, !literature else {
                    throw Problem.message("Remove linked outlines and public search before sending through the host Mac.")
                }
            }
            let material = nextContext.selection
            let readings = try readingsForMessage(material)
            let idToOpen = try modelChat()
            if location.screen == .home { visit(.item(idToOpen), goal: goal) }
            guard let chat, activity[chat.id] == nil else { throw Problem.message("Wait for this response, or start a separate conversation.") }
            var options = AgentOptions.load()
            options.applyModels(workspace: try store().id, chat: chat.id, project: modelProject, goal: modelGoal)
            options.access = effectiveAccess
            options.literature = literature
            let outlines = isWorkspaceChat ? linkedWorkspaces : []
            if !outlines.isEmpty, effectiveAccess != .full {
                throw Problem.message("Remove the outlines or choose Full access before sending.")
            }
            let prepared = preparedQuestion
            let question = try Question(chat: chat.id, goal: isWorkspaceChat ? nil : goal ?? chat.record.goals.first, text: text, mode: mode, selection: material,
                                    additional: extraContext, excluded: excludedContext, annotate: annotate,
                                    replyingTo: annotate ? replyingTo : nil,
                                    companions: readings, options: options,
                                    retryOf: chat.record.content.conversation?.turns.first { $0.id == retryOf && $0.question == text }?.id,
                                    workspaceChat: isWorkspaceChat, linkedWorkspaces: outlines, sketch: sketch)
                .resuming(prepared, in: chat)
            let outbound = remote ? try store().stageHostImages(question, in: chat) : chat
            if outbound.revision != chat.revision { accept(outbound) }
            let staged = outbound.record.content.conversation?.turns.first { $0.id == question.id && $0.isSavedQuestion }
            retryOf = nil
            let id = chat.id
            composer = ""
            linkedWorkspaces = []
            sketch = nil
            extraContext = []
            excludedContext = []
            attachment = nil
            access = AgentOptions.defaultAccess
            literature = false
            activity[id] = "Preparing context…"
            answering[id] = AnswerClock(task: question.id, requested: question.requestedPick)
            streaming[id] = ""
            let stream = StreamBuffer()
            let hooks = AgentHooks(progress: { message in
                await MainActor.run { self.activity[id] = message }
            }, execution: { info in
                await MainActor.run {
                    guard self.answering[id]?.task == question.id else { return }
                    self.answering[id]?.execution = ModelPick(model: info.model, effort: info.effort)
                }
            }, delta: { text in
                if let visible = await stream.append(text) {
                    await MainActor.run { self.streaming[id] = visible }
                }
            }, approve: { addition in
                await self.approve(addition)
            }, prepare: {
                try await MainActor.run { try self.flush() }
            }, changed: { item in
                await MainActor.run { self.accept(item) }
            }, preferences: .shared)
            perform("Agent · " + text.clipped(48), record: id, finish: { [self] in
                streaming[id] = nil
                activity[id] = nil
                answering[id] = nil
                if !remote { AccountModels.shared.refresh(force: true) }
                for request in additions where request.task == question.id { decide(request, allow: false) }
            }) { [self] library in
                let answer: Answer
                if remote {
                    do { answer = try await askOnHost(question, base: outbound.revision, hooks: hooks) }
                    catch {
                        if !Task.isCancelled { restoreFailedQuestion(question, prepared: staged ?? prepared) }
                        throw error
                    }
                } else { answer = try await Session(library: library, hooks: hooks).ask(question) }
                if activeChat == id, goal == nil, let created = answer.conversation.record.goals.first,
                   composer.isEmpty, attachment == nil, sketch == nil, drawing == nil, extraContext.isEmpty, excludedContext.isEmpty {
                    if location.screen == .home || location.screen == .item(id) {
                        visit(.item(created))
                        chooseChat(answer.conversation, expanded: false)
                    } else if let material, selected?.id == material.record,
                              selected?.record.goals.contains(created) == true {
                        visit(location.screen, goal: created, anchor: location.anchor)
                        chooseChat(answer.conversation, expanded: false)
                    }
                }
                if answer.conversation.id != id { tell("Response saved in \(answer.conversation.title)") }
                if answer.turn.status == .failed { tell("Agent stopped · \(answer.turn.trace)") }
                if answer.turn.status == .stale { tell("Context changed during this response") }
            }
        }
    }

    func approve(_ addition: Addition) async -> Bool {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(returning: false); return }
                if let id = answering.first(where: { $0.value.task == addition.task })?.key { answering[id]?.pause = .now }
                additions.append(addition)
                decisions[addition.id] = continuation
            }
        } onCancel: {
            Task { @MainActor in self.decide(addition, allow: false) }
        }
    }

    func decide(_ addition: Addition, allow: Bool) {
        if let id = answering.first(where: { $0.value.task == addition.task })?.key { answering[id]?.resume() }
        additions.removeAll { $0.id == addition.id }
        decisions.removeValue(forKey: addition.id)?.resume(returning: allow)
    }

    func inspectTrace(_ turn: Turn) {
        attempt {
            guard let digest = turn.request else { throw Problem.message("No transport receipt is available for this turn.") }
            let trace = try store().agentTrace(digest, for: turn.id)
            panel = .request(turn, trace)
        }
    }
}

private actor StreamBuffer {
    private var received = ""
    private var last = Date.distantPast
    func append(_ chunk: String) -> String? {
        received += chunk
        let now = Date()
        guard now.timeIntervalSince(last) >= 0.09 else { return nil }
        last = now
        return received
    }
}

extension Library {
    func agentTrace(_ digest: String, for id: UUID) throws -> AgentTrace {
        let trace = try Codec.decode(AgentTrace.self, vault.data(digest))
        guard trace.turn == id, trace.manifest.workspace == self.id else {
            throw Problem.message("The request belongs to a different exchange or workspace.")
        }
        return trace
    }
}
