import Foundation
import Network
import Combine
import Providers

extension NearbyQuestion {
    func prepare(workspace: UUID, state: LibraryState, excluding: Set<UUID>, options: AgentOptions,
                 allowedModels: [HostModel] = []) throws -> ShortResponse {
        try validate(for: workspace)
        guard case .codexChatGPT = options.route else { throw NearbyFailure.account }
        guard let item = state.current[record], item.revision == revision, !item.record.archived,
              state.conflicts[record] == nil, state.waiting[record] == nil,
              !excluding.contains(record), !item.record.refers(to: excluding) else { throw NearbyFailure.unavailable }
        if let model, !allowedModels.contains(model) { throw NearbyFailure.account }
        var choice = options
        choice.applyModels(workspace: workspace, chat: item.kind == .conversation ? item.id : nil,
                           project: item.record.content.project == nil ? nil : item.id, goal: item.record.goals.first,
                           model: model?.id, effort: model?.effort)
        var input: [ProviderInput] = [.text(passage), .text(question)]
        if let sketchPNG {
            input.append(.text("Attached handwritten work. Ask if a symbol is unclear."))
            input.append(.image(ProviderImage(data: sketchPNG, format: .png)))
        }
        let request = ProviderRequest(route: .codexChatGPT, model: choice.model, effort: choice.effort, instructions: """
            \(MathematicalReply.passage)
            The first message is a quotation. The second is the reader’s question.
            """, input: input)
        return ShortResponse(request: request, workspace: workspace, purpose: .answer,
                             goal: item.record.goals.first, material: record)
    }
}

@MainActor
final class NearbyHost: ObservableObject {
    let session: NearbySession
    let expires = Date().addingTimeInterval(7200)
    @Published private(set) var running = true
    @Published private(set) var responding = false
    @Published private(set) var ready = false
    @Published private(set) var failure: String?
    var onStop: (() -> Void)?
    private let listener: NWListener
    private let respond: @MainActor (NearbyMessage) async throws -> NearbyResponse
    private var tasks = [UUID: Task<Void, Never>]()
    private var timer: Task<Void, Never>?

    init(workspace: UUID, loopback: Bool = false,
         calculator: (@MainActor (NearbyCalculation) async throws -> CalculationResponse)? = nil,
         answer: @escaping @MainActor (NearbyQuestion) async throws -> NearbyReply) throws {
        session = NearbySession(workspace: workspace)
        respond = { message in
            switch message {
            case .question(let question): return try await .success(answer(question))
            case .calculator(let request):
                guard let calculator else { throw NearbyFailure.calculator }
                return try await .calculation(calculator(request))
            }
        }
        listener = try NWListener(using: session.parameters(loopback: loopback))
        listener.service = NWListener.Service(name: session.name, type: NearbySession.service)
        listener.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self, self.running else { return }
                switch state {
                case .ready: self.ready = true
                case .failed:
                    self.failure = NearbyFailure.disconnected.localizedDescription
                    self.stop()
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                guard let self, self.running, self.tasks.count < 4 else { connection.cancel(); return }
                self.accept(connection)
            }
        }
        listener.start(queue: .main)
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(7200)) } catch { return }
            self?.stop()
        }
    }

    func stop() {
        running = false
        ready = false
        listener.cancel()
        onStop?()
        onStop = nil
        timer?.cancel()
        for task in tasks.values { task.cancel() }
    }

    private func accept(_ connection: NWConnection) {
        let id = UUID()
        connection.start(queue: .main)
        tasks[id] = Task {
            defer {
                connection.cancel()
                tasks[id] = nil
            }
            do {
                let request: NearbyMessage = try await connection.withDeadline(.seconds(12)) { try await connection.readFrame() }
                try Task.checkCancellation()
                guard running, Date() < expires else { return }
                guard !responding else {
                    try await connection.writeFrame(NearbyResponse.failure(.busy))
                    return
                }
                responding = true
                defer { responding = false }
                try await connection.withDeadline(.seconds(94)) {
                    try await self.respond(to: request, over: connection)
                }
            } catch { return }
        }
    }

    private func respond(to request: NearbyMessage, over connection: NWConnection) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                _ = try await connection.readBytes(1)
                throw NearbyFailure.disconnected
            }
            group.addTask { @MainActor in
                let result: NearbyResponse
                do {
                    try Task.checkCancellation()
                    try request.validate(for: self.session.workspace)
                    result = try await self.respond(request)
                } catch {
                    result = .failure(error as? NearbyFailure ?? .reply)
                }
                try Task.checkCancellation()
                try await connection.writeFrame(result)
            }
            defer {
                group.cancelAll()
                connection.cancel()
            }
            _ = try await group.next()
        }
    }
}

extension Desk {
    func startNearby() throws {
        guard let library, nearbyHost?.running != true else { return }
        guard AgentOptions.load().route == .codexChatGPT else { throw NearbyFailure.account }
        nearbyHost = try NearbyHost(workspace: library.id, calculator: { [weak self] request in
            guard let self, let id = self.library?.id, !self.quitting else { throw NearbyFailure.disconnected }
            let ticket = UUID()
            let task = Task { try await request.perform(in: id, options: .load()) }
            self.jobs.append(Job(id: ticket, label: "Mobile calculator", record: nil, cancel: { task.cancel() }))
            defer { self.jobs.removeAll { $0.id == ticket } }
            return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        }) { [weak self] message in
            guard let self, let workspace = self.library?.id, !self.quitting else { throw NearbyFailure.disconnected }
            let reply = try message.prepare(workspace: workspace, state: self.state,
                                            excluding: self.excludedContext.union(self.dirty), options: AgentOptions.load())
            let task = Task { try await reply.complete(timeout: .seconds(85), maxBytes: 12_000) }
            let ticket = reply.request.id
            self.jobs.append(Job(id: ticket, label: "Mobile question", record: message.record, cancel: { task.cancel() }))
            defer { self.jobs.removeAll { $0.id == ticket } }
            do {
                let result = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
                return NearbyReply(answer: result.text, model: result.execution.model, effort: result.execution.effort,
                                   usage: UsageTotals(result.usage), receivedSketch: message.sketchPNG == nil ? nil : true)
            } catch ProviderError.chatGPTLoginRequired { throw NearbyFailure.account }
        }
    }

    func stopNearby() {
        nearbyHost?.stop()
        nearbyHost = nil
    }
}
