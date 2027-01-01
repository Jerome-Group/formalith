import Foundation

extension Desk {
    func prepareRetry(_ turn: Turn) throws {
        guard let chat, turn.chatID == nil || turn.chatID == chat.id, activity[chat.id] == nil,
              !turn.isSavedQuestion, chat.record.content.conversation?.turns.contains(turn) == true else {
            throw Problem.message("Reopen this exchange when the conversation is idle.")
        }
        guard composer.isEmpty, preparedQuestion == nil, retryOf == nil, drawing == nil,
              sketch == nil, replyingTo == nil, extraContext.isEmpty, linkedWorkspaces.isEmpty,
              attachment == nil || attachment == turn.passage,
              readAlong.isEmpty || readAlong == turn.companions else {
            throw Problem.message("Finish or clear this draft before preparing another question.")
        }
        let library = try store()
        let trace = try turn.request.map { try library.agentTrace($0, for: turn.id) }
        let excluded = excludedContext.union(trace?.manifest.excluded ?? [])
        var additional = Set(trace?.attachedRecords ?? [])
        if let annotation = turn.annotation { additional.insert(annotation.record) }
        guard !turn.intersects(excluded), additional.isDisjoint(with: excluded),
              trace?.manifest.linkedWorkspaces?.isEmpty != false else {
            throw Problem.message("Check exclusions and linked workspaces before reusing this question.")
        }
        let missing = Problem.message("An attachment changed or is unavailable. Reopen it before asking again.")
        for id in additional {
            guard let current = state.current[id], !current.record.archived,
                  state.waiting[id] == nil, state.conflicts[id] == nil,
                  !current.record.refers(to: excluded),
                  trace?.manifest.revisions[id].map({ $0 == current.revision }) ?? true else { throw missing }
        }
        let readings = [turn.passage, turn.sketch, turn.annotation].compactMap { $0 } + (turn.companions ?? [])
        for ref in readings {
            guard let current = state.current[ref.record], !current.record.archived, state.available(ref),
                  state.waiting[ref.record] == nil, state.conflicts[ref.record] == nil else { throw missing }
            let item = try current.revision == ref.revision ? current : library.dereference(ref)
            guard item.contains(ref), item.kind == .conversation || !item.record.refers(to: excluded) else { throw missing }
            if let image = ref.region?.snapshot {
                guard let data = try? library.vault.data(image), !data.isEmpty else { throw missing }
            }
            if ref == turn.sketch {
                guard current.revision == ref.revision, let sketch = item.record.content.note?.sketch,
                      let data = try? library.vault.data(sketch.preview), Sketch.isPreview(data) else { throw missing }
            }
            if ref == turn.annotation {
                guard current.revision == ref.revision, item.record.content.annotation?.passage == turn.passage else { throw missing }
            }
        }
        if trace?.access != AgentOptions.Access.full.rawValue { access = .scoped }
        excludedContext = excluded
        extraContext = additional
        mode = turn.mode
        attachment = turn.passage
        readAlong = turn.companions ?? []
        sketch = turn.sketch
        replyingTo = turn.annotation
        retryOf = turn.id
        composer = turn.question
        focusAgent()
    }

    func prepareQuestion(_ turn: Turn) {
        guard let chat, turn.chatID == nil || turn.chatID == chat.id,
              chat.record.content.conversation?.turns.contains(where: { $0.matchesDraft(turn) }) == true,
              !turn.intersects(excludedContext) else {
            tell("This question changed or includes excluded material.")
            return
        }
        guard composer.nonempty == nil, drawing == nil, sketch == nil || sketch == turn.sketch,
              attachment == nil || attachment == turn.passage, replyingTo == nil,
              readAlong.isEmpty || readAlong == turn.companions else {
            tell("Finish the current draft or clear it before loading a saved question.")
            return
        }
        retryOf = nil
        mode = turn.mode
        attachment = turn.passage
        readAlong = turn.companions ?? []
        sketch = turn.sketch
        composer = turn.question
        preparedQuestion = turn
        focusAgent()
    }

    /// Explicit jumps from Contents or a saved exchange link can focus an empty composer.
    func focusReply(_ id: UUID?, replacing previous: Reference? = nil) -> Reference? {
        guard let chat, let turns = chat.record.content.conversation?.turns, composer.isEmpty,
              preparedQuestion == nil, retryOf == nil, replyingTo == nil, extraContext.isEmpty,
              sketch == nil, drawing == nil, readAlong.isEmpty, activity[chat.id] == nil,
              attachment == nil || attachment == previous else { return nil }
        if previous != nil, attachment == previous { attachment = nil }
        guard let id, id != turns.last?.id, let turn = turns.first(where: { $0.id == id }),
              turn.status == .finished, !turn.answer.isEmpty, !excludedContext.contains(chat.id),
              !turn.intersects(excludedContext) else { return nil }
        let target = chat.reference(block: id)
        attachment = target
        return target
    }

    func prepareDirection(_ prompt: String, from turn: Turn) {
        guard let chat, let turns = chat.record.content.conversation?.turns,
              turns.contains(where: { $0 == turn }), !turn.intersects(excludedContext),
              turn.nextQuestions?.directions.contains(prompt) == true else {
            tell("This reply changed or its context is excluded.")
            return
        }
        let attached = attachment?.record == chat.id && attachment?.block == turn.id
        let topic = attached || turns.last?.id == turn.id ? "" : turn.replyLead(in: turns)
        composer += (composer.isEmpty ? "" : "\n") + topic + prompt
        focusAgent()
    }
}

extension Question {
    func resuming(_ saved: Turn?, in conversation: Saved) throws -> Self {
        guard let saved, saved.passage == selection else { return self }
        guard conversation.id == chat, saved.chatID == nil || saved.chatID == chat,
              conversation.record.content.conversation?.turns.contains(where: { $0.matchesDraft(saved) }) == true,
              !saved.intersects(excluded) else {
            throw Problem.message("The saved question changed or includes excluded material. Reopen the question.")
        }
        var result = self
        result.draft = conversation.reference(block: saved.id)
        if saved.question == text, saved.mode == mode, saved.sketch == sketch, !annotate, replyingTo == nil,
           (saved.companions ?? []) == companions, retryOf == nil {
            result.id = saved.id
        }
        return result
    }
}
