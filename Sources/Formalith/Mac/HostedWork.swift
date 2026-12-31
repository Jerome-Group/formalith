import Foundation
import Network
import Providers

extension MacHost {
    var services: HostServices {
        let settings = options()
        let models = settings.route == .codexChatGPT && allowsWork ? catalog() : []
        let main = settings.main.effective(in: models, route: settings.route)
        let codex = settings.route == .codexChatGPT && allowsWork
        var choices: [HostModel] = []
        if codex {
            for item in models.prefix(32) where item.id.utf8.count <= 100 {
                let levels = item.efforts.isEmpty ? [item.defaultEffort] : item.efforts.prefix(8).map(Optional.some)
                choices += levels.map { HostModel(id: item.id, effort: $0) }
            }
        }
        return HostServices(model: codex ? main.model.map { HostModel(id: $0, effort: main.effort) } : nil,
                            choices: choices, fullAccess: settings.access == .full,
                            review: settings.reviewChanges, calculations: allowsWork)
    }

    func execute(_ request: HostWork, from device: UUID, over connection: NWConnection) async throws -> HostResult {
        guard allowsWork else { throw HostFailure.declined }
        let target = try library(request.workspace)
        guard canStart(request), active[request.workspace] == nil, active.count < 4,
              !active.values.contains(where: { $0.id == request.id }) else {
            throw HostFailure.busy
        }
        let lease = try acquire(target)
        defer { withExtendedLifetime(lease) {} }
        let send: @Sendable (HostEvent) async -> Void = { event in
            guard !Task.isCancelled else { return }
            try? await connection.writeFrame(HostReply.event(event))
        }
        let worker = Task { [self] in
            try Task.checkCancellation()
            let options = options()
            switch request.action {
            case .nearby(let message):
                do {
                    try message.validate(for: target.id)
                    switch message {
                    case .calculator(let operation):
                        let result = try await operation.perform(in: target.id, options: options)
                        return HostResult.nearby(.calculation(result))
                    case .question(let question):
                        let response = try question.prepare(workspace: target.id, state: target.read(),
                                                            excluding: exclusions(), options: options,
                                                            allowedModels: services.choices)
                        let answer = try await response.complete(timeout: .seconds(85), maxBytes: 12_000)
                        let reply = NearbyReply(answer: answer.text, model: answer.execution.model,
                                                effort: answer.execution.effort, usage: UsageTotals(answer.usage),
                                                receivedSketch: question.sketchPNG == nil ? nil : true)
                        return .nearby(.success(reply))
                    }
                } catch ProviderError.chatGPTLoginRequired { return .nearby(.failure(.account)) }
                catch { return .nearby(.failure(error as? NearbyFailure ?? .reply)) }
            case .ask(let prompt):
                let hooks = AgentHooks(progress: { await send(.progress($0)) },
                                       execution: { await send(.model(HostModel(id: $0.model, effort: $0.effort))) },
                                       delta: { await send(.delta($0)) },
                                       approve: { [self] addition in
                                           await send(.progress("Waiting for approval on Mac"))
                                           return await self.approve(addition)
                                       }, prepare: { [self] in
                                           try await self.prepareWork(target, device: device)
                                       }, changed: { [self] _ in
                                           await self.publish(target)
                                       }, preferences: preferences, settings: self.options)
                let question = try makeQuestion(prompt, task: request.id, in: target, options: options)
                let result = try await answer(target, question, hooks)
                return .saved(result.conversation.id, result.conversation.revision)
            case .execute(let task):
                let item = try checked(task.item, revision: task.revision, in: target)
                guard let project = item.record.content.project, task.through.map({ $0 >= 0 && $0 < 100_000 && project.language == .notebook }) ?? true else {
                    throw HostFailure.declined
                }
                let fields = ["paired-project", device.uuidString, item.id.uuidString, item.revision, task.through.map(String.init) ?? "all"]
                let receipt = try RunReceipt(id: request.id, signature: Codec.encode(fields).digest)
                if let prior = try receipt.previous(in: target) { return .saved(prior.id, prior.revision) }
                if project.language != .manuscript {
                    await send(.progress("Waiting for approval on Mac"))
                    let grant = TaskGrant(operation: "Run " + project.language.rawValue, record: item.id,
                                          revision: item.revision, path: project.root)
                    let addition = Addition(task: request.id, grant: grant, title: item.title,
                                            reason: "A paired device requested this run in " + target.root.lastPathComponent + ".",
                                            code: project.reviewSource)
                    guard await approve(addition) else { throw HostFailure.declined }
                }
                await send(.progress("Running on Mac"))
                try prepareWork(target, device: device)
                _ = try checked(item.id, revision: item.revision, in: target)
                let saved = try await receipt.perform(in: target, target: item, source: item.record.text,
                                                      action: project.language.rawValue) { runner in
                    try await runner.execute(item, through: task.through)
                }
                await publish(target)
                return .saved(saved.id, saved.revision)
            }
        }
        let job = HostJob(id: request.id, client: device, chat: request.chat, cancel: { worker.cancel() })
        active[target.id] = job
        onStart?(job)
        if job.chat != nil { changed() }
        defer {
            active[target.id] = nil
            onFinish?(job)
            if job.chat != nil { changed() }
        }
        do {
            return try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        } catch let failure as HostFailure { throw failure }
        catch { throw HostFailure.operation }
    }

    private func prepareWork(_ target: Library, device: UUID) throws {
        try Task.checkCancellation()
        guard allowsWork, !paused, devices.contains(where: { $0.id == device }),
              try library(target.id).root.path == target.root.path else { throw HostFailure.declined }
        _ = try activeWriter?(target)
    }

    private func publish(_ target: Library) async {
        changed()
        await onChange?(target)
    }

    private func checked(_ id: UUID, revision: String, in target: Library) throws -> Saved {
        let state = try target.read()
        guard let item = state.current[id], item.revision == revision, state.conflicts[id] == nil,
              state.waiting[id] == nil, !item.record.archived else { throw HostFailure.stale }
        let excluded = exclusions()
        guard !excluded.contains(id), !item.record.refers(to: excluded) else { throw HostFailure.declined }
        return item
    }

    private func makeQuestion(_ prompt: HostQuestion, task: UUID, in target: Library, options: AgentOptions) throws -> Question {
        guard options.route == .codexChatGPT else { throw HostFailure.account }
        let chat = try checked(prompt.chat, revision: prompt.base, in: target)
        guard let dialogue = chat.record.content.conversation,
              !dialogue.turns.contains(where: { $0.id == task && !$0.isSavedQuestion }), prompt.text.nonempty != nil,
              prompt.text.utf8.count <= 128_000, prompt.companions.count <= 24, prompt.additional.count <= 128 else {
            throw HostFailure.stale
        }
        var settings = options
        if let chosen = prompt.model {
            guard services.choices.contains(chosen) else { throw HostFailure.account }
            settings.main = ModelPick(model: chosen.id, effort: chosen.effort)
        } else {
            settings.applyModels(workspace: target.id, chat: chat.id, project: prompt.selection?.record, goal: prompt.goal)
        }
        if !prompt.fullAccess { settings.access = .scoped }
        settings.literature = false
        return Question(id: task, chat: chat.id, goal: prompt.goal, text: prompt.text, mode: prompt.mode,
                        selection: prompt.selection, additional: prompt.additional, excluded: prompt.excluded.union(exclusions()),
                        annotate: prompt.annotate, replyingTo: prompt.replyingTo, companions: prompt.companions, options: settings,
                        retryOf: prompt.retryOf, workspaceChat: dialogue.workspace == true, sketch: prompt.sketch,
                        draft: prompt.draft.map { chat.reference(block: $0) })
    }
}

struct HostJob: Sendable {
    let id: UUID
    let client: UUID
    let chat: UUID?
    let cancel: @Sendable () -> Void
}

extension Project {
    var reviewSource: String {
        files.keys.sorted().map { name in
            "\(name)\n" + (files[name]?.text ?? "[Binary attachment]")
        }.joined(separator: "\n\n")
    }
}
