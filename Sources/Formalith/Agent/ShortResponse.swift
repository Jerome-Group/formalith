import Foundation
import Providers

struct ShortResponse: Sendable {
    let request: ProviderRequest
    let workspace: UUID
    let purpose: UsageEntry.Purpose
    var chat: UUID?
    var goal: UUID?
    var material: UUID?

    func complete(timeout: Duration = .seconds(15)) async throws -> ProviderCompletion {
        try Task.checkCancellation()
        return try await withThrowingTaskGroup(of: ProviderCompletion.self) { group in
            group.addTask { try await receive() }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw ProviderError.timedOut
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw CancellationError() }
            return first
        }
    }

    private func receive() async throws -> ProviderCompletion {
        let start = ContinuousClock.now
        let client = ProviderClient(codexExecutable: Device.codex)
        let journal = UsageJournal(workspace)
        var usage = UsageEntry(request: request, purpose: purpose, chat: chat, goal: goal, material: material)
        var bytes = 0
        do {
            for try await event in client.stream(request) {
                usage.observe(event)
                try Task.checkCancellation()
                switch event {
                case .textDelta(let fragment):
                    bytes += fragment.utf8.count
                    guard bytes <= 2_000 else { throw Problem.message("The suggestion was too long.") }
                case .toolCall: throw Problem.message("A suggestion cannot run a tool.")
                case .completed(let value):
                    guard ["stop", "completed"].contains(value.finishReason), !value.text.trimmed.isEmpty,
                          value.text.utf8.count <= 2_000 else { throw Problem.message("No short suggestion was returned.") }
                    usage.seconds = start.duration(to: .now).inSeconds
                    usage.status = Turn.Status.finished.rawValue
                    try journal.save(usage)
                    return value
                default: break
                }
            }
            try Task.checkCancellation()
            throw Problem.message("No suggestion was received.")
        } catch {
            usage.status = Task.isCancelled ? "cancelled" : "failed"
            usage.seconds = start.duration(to: .now).inSeconds
            try journal.save(usage)
            throw error
        }
    }
}
