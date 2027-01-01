import Foundation

extension Library {
    /// The host syncs assets reachable from saved revisions. A newly cropped
    /// page exists only on this Mac until Send gives it an owner.
    func stageHostImages(_ request: Question, in chat: Saved) throws -> Saved {
        let readings = [request.selection].compactMap { $0 } + request.companions
        let images = Set(readings.compactMap(\.region?.snapshot))
        guard !images.isEmpty else { return chat }
        guard request.chat == chat.id, !chat.record.archived,
              var dialogue = chat.record.content.conversation,
              readings.allSatisfy({ !request.excluded.contains($0.record) }) else { throw HostFailure.stale }
        var message = Turn(id: request.id, mode: request.mode, question: request.text,
                           passage: request.selection, companions: request.companions.isEmpty ? nil : request.companions,
                           status: .finished, chatID: chat.id, sketch: request.sketch)
        if let original = request.draft {
            guard original.record == chat.id, original.revision == chat.revision,
                  let saved = dialogue.turns.first(where: { $0.id == original.block }),
                  saved.isSavedQuestion, saved.passage == request.selection else { throw HostFailure.stale }
            message.submittedExcerpt = saved.submittedExcerpt
        }
        if let existing = dialogue.turns.first(where: { $0.id == request.id }) {
            guard existing.matchesDraft(message) else { throw HostFailure.stale }
            return chat
        }
        guard message.isSavedQuestion else { throw HostFailure.stale }
        for digest in images { _ = try vault.data(digest) }
        dialogue.turns.append(message)
        var next = chat.record
        next.content = .conversation(dialogue)
        return try save(next, base: chat.revision)
    }
}

extension Desk {
    func startDevices() {
        host.approve = { [weak self] addition in
            guard let self, !self.quitting else { return false }
            return await self.approve(addition)
        }
        host.preferences = .shared
        host.exclusions = { [weak self] in (self?.excludedContext ?? []).union(self?.dirty ?? []) }
        host.catalog = {
            let account = AccountModels.shared
            if account.route != .codexChatGPT || account.catalog == nil { account.refresh() }
            return account.route == .codexChatGPT ? account.catalog?.models ?? [] : []
        }
        host.canStart = { [weak self] request in
            guard let self, !self.quitting, !self.jobs.contains(where: { $0.id == request.id }),
                  !self.answering.values.contains(where: { $0.task == request.id }) else { return false }
            guard let id = request.chat else { return true }
            return self.activity[id] == nil
        }
        host.onStart = { [weak self] job in
            self?.jobs.append(Job(id: job.id, label: "Paired device", record: job.chat, cancel: job.cancel))
            if let chat = job.chat { self?.activity[chat] = "Answering on a paired device…" }
        }
        host.onFinish = { [weak self] job in
            guard let self else { return }
            self.jobs.removeAll { $0.id == job.id }
            if let chat = job.chat { self.activity[chat] = nil }
            for pending in self.additions where pending.task == job.id { self.decide(pending, allow: false) }
        }
        host.activeWriter = { [weak self] library in
            guard let self, !self.quitting, !self.loading else { throw HostFailure.busy }
            guard self.library?.root.path == library.root.path else { return nil }
            try self.flush()
            return self.writer
        }
        host.onCreation = { [weak self] url in self?.workspaces.register(url) }
        host.onChange = { [weak self] library in
            guard self?.library?.root.path == library.root.path else { return }
            await self?.refresh()
        }
        host.mergePolicy = { [weak self] in
            DeviceMergePolicy(.load(), excluding: (self?.excludedContext ?? []).union(self?.dirty ?? []))
        }
        link.prepare = { [weak self] id in
            guard let self, !self.quitting else { throw HostFailure.busy }
            if self.connectedSpace?.id == id { try self.flush() }
        }
        link.didReceive = { [weak self] id in
            if self?.connectedSpace?.id == id { await self?.refresh() }
        }
        do { try host.resume() } catch { report(error, title: "Couldn’t resume hosting") }
        do { try link.restore() } catch { report(error, title: "Couldn’t restore the Mac connection") }
    }

    func askOnHost(_ question: Question, base: String, hooks: AgentHooks) async throws -> Answer {
        guard let id = connectedSpace?.id else { throw HostFailure.offline }
        let input = HostQuestion(chat: question.chat, base: base, goal: question.goal, text: question.text, mode: question.mode,
                                 selection: question.selection, additional: question.additional, excluded: question.excluded,
                                 annotate: question.annotate, replyingTo: question.replyingTo, companions: question.companions,
                                 retryOf: question.retryOf, sketch: question.sketch, fullAccess: question.options.access == .full,
                                 model: link.override, draft: question.draft?.block)
        let work = HostWork(id: question.id, workspace: id, action: .ask(input))
        let record = try await link.perform(work) { [weak self] event in
            switch event {
            case .delta(let text): await hooks.delta(text)
            case .progress(let text): await hooks.progress(text)
            case .model(let choice):
                await self?.showModel(choice, for: question)
            }
        }
        guard let turn = record.record.content.conversation?.turns.first(where: { $0.id == work.id }) else {
            throw HostFailure.incomplete
        }
        return Answer(conversation: record, turn: turn)
    }

    private func showModel(_ choice: HostModel, for question: Question) {
        if answering[question.chat]?.task == question.id {
            answering[question.chat]?.execution = ModelPick(model: choice.id, effort: choice.effort)
        }
    }

    func openConnected(_ space: HostedSpace, merging: Bool = false) async throws {
        try flush()
        guard jobs.isEmpty, !loading else { throw HostFailure.busy }
        let root = try await link.open(space, merging: merging)
        if library?.root.path == root.path {
            panel = nil
            await refresh()
        } else {
            open(root)
        }
    }
}
