import Foundation
import Network

struct HostModel: Codable, Sendable, Hashable {
    var id: String
    var effort: String?
    var label: String { [id, effort].compactMap { $0 }.joined(separator: " · ") }
}

struct HostServices: Codable, Sendable, Equatable {
    var model: HostModel?
    var choices: [HostModel]
    var fullAccess: Bool
    var review: Bool
    var calculations: Bool
}

struct HostQuestion: Codable, Sendable {
    var chat: UUID
    var base: String
    var goal: UUID?
    var text: String
    var mode: TutorMode
    var selection: Reference?
    var additional: Set<UUID> = []
    var excluded: Set<UUID> = []
    var annotate = false
    var replyingTo: Reference?
    var companions: [Reference] = []
    var retryOf: UUID?
    var sketch: Reference?
    var fullAccess = false
    var model: HostModel?
    var draft: UUID?
}

struct HostProject: Codable, Sendable {
    let item: UUID
    let revision: String
    var through: Int?
}

struct HostWork: Codable, Sendable {
    enum Action: Codable, Sendable {
        case nearby(NearbyMessage)
        case ask(HostQuestion)
        case execute(HostProject)
    }

    var id = UUID()
    let workspace: UUID
    let action: Action

    // Leave time for final bookkeeping on the host, then for the client to receive the revision.
    static let answerSeconds = 1_320
    var replyDeadline: Duration { HostRequest.work(self).deadline + .seconds(30) }

    var chat: UUID? {
        if case .ask(let question) = action { return question.chat }
        return nil
    }
}

enum HostEvent: Codable, Sendable {
    case progress(String)
    case model(HostModel)
    case delta(String)
}

extension HostRequest {
    var deadline: Duration {
        switch self {
        case .follow: .seconds(86_400)
        case .work(let work) where work.chat != nil: .seconds(HostWork.answerSeconds)
        default: .seconds(600)
        }
    }
}

enum HostResult: Codable, Sendable {
    case nearby(NearbyResponse)
    case saved(UUID, String)
}

extension HostClient {
    func perform(_ work: HostWork,
                 observe: @escaping @Sendable (HostEvent) async -> Void = { _ in }) async throws -> HostResult {
        try Task.checkCancellation()
        return try await withTaskCancellationHandler {
            try await request(.work(work), timeout: work.replyDeadline) { connection in
                while true {
                    switch try await connection.hostReply() {
                    case .event(let event): await observe(event)
                    case .result(let result): return result
                    default: throw HostFailure.version
                    }
                }
            }
        } onCancel: {
            Task {
                _ = try? await request(.cancel(work.id)) { try await $0.hostReply() }
            }
        }
    }
}

/// The temporary, question-only code still works without granting workspace access.
enum MacAssistant: Sendable {
    case guest(NearbySession)
    case host(HostClient, UUID)

    var workspace: UUID {
        switch self {
        case .guest(let session): session.workspace
        case .host(_, let id): id
        }
    }

    var identity: String {
        switch self {
        case .guest(let session): session.name
        case .host(let client, _): client.id.uuidString
        }
    }

    func ask(_ message: NearbyQuestion) async throws -> NearbyReply {
        switch self {
        case .guest(let session): return try await session.ask(message)
        case .host(let peer, let id):
            try message.validate(for: id)
            let answer = try await peer.perform(HostWork(workspace: id, action: .nearby(.question(message))))
            if case .nearby(.failure(let error)) = answer { throw error }
            guard case .nearby(.success(let reply)) = answer else { throw NearbyFailure.reply }
            if message.sketchPNG != nil, reply.receivedSketch != true { throw NearbyFailure.sketch }
            return reply
        }
    }

    func calculate(_ step: NearbyCalculation.Step) async throws -> CalculationResponse {
        switch self {
        case .guest(let session): return try await session.calculate(step)
        case .host(let peer, let id):
            let message = NearbyCalculation(workspace: id, calculation: step)
            try message.validate(for: id)
            let answer = try await peer.perform(HostWork(workspace: id, action: .nearby(.calculator(message))))
            if case .nearby(.failure(let error)) = answer { throw error }
            guard case .nearby(.calculation(let result)) = answer else { throw NearbyFailure.calculator }
            return try result.checked(for: step)
        }
    }
}

extension MacLink {
    func perform(_ work: HostWork,
                 observe: @escaping @Sendable (HostEvent) async -> Void = { _ in }) async throws -> Saved {
        let id = work.workspace
        let peer = try online(id)
        try await sync(id)
        guard try online(id).id == peer.id else { throw HostFailure.offline }
        let reply = try await peer.perform(work, observe: observe)
        guard case .saved(let key, let revision) = reply,
              try online(id).id == peer.id else { throw HostFailure.incomplete }
        try await sync(id)
        let library = try Library(location(id))
        guard library.id == id, let saved = try library.history(key).first(where: { $0.revision == revision }) else {
            throw HostFailure.incomplete
        }
        return saved
    }
}
