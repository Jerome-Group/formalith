import Foundation
import Providers

struct ShortReply: Sendable {
    let text: String
    let execution: ProviderExecution
    let usage: UsageEntry
    var reportedTokens: Int64? { usage.samples.reportedTotal }
}

struct ShortResponse: Sendable {
    let request: ProviderRequest
    let workspace: UUID
    let purpose: UsageEntry.Purpose
    var chat: UUID?
    var goal: UUID?
    var material: UUID?
    var assisting: UUID?

    func complete(timeout: Duration = .seconds(15), maxBytes: Int = 2_000) async throws -> ShortReply {
        try Task.checkCancellation()
        return try await withThrowingTaskGroup(of: ShortReply.self) { group in
            group.addTask { try await receive(maxBytes: maxBytes) }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw ProviderError.timedOut
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { throw CancellationError() }
            return first
        }
    }

    private func receive(maxBytes: Int) async throws -> ShortReply {
        let start = ContinuousClock.now
        let client = ProviderClient(codexExecutable: Device.codex)
        let journal = UsageJournal(workspace)
        var usage = UsageEntry(request: request, purpose: purpose, chat: chat, goal: goal, material: material)
        usage.assisting = assisting
        var bytes = 0
        do {
            for try await event in client.stream(request) {
                usage.observe(event)
                try Task.checkCancellation()
                switch event {
                case .textDelta(let fragment):
                    bytes += fragment.utf8.count
                    guard bytes <= maxBytes else { throw Problem.message("The response was too long for this panel.") }
                case .toolCall: throw Problem.message("Tools are off for short replies.")
                case .completed(let value):
                    guard ["stop", "completed"].contains(value.finishReason), !value.text.trimmed.isEmpty,
                          value.text.utf8.count <= maxBytes else { throw Problem.message("No complete short reply was returned.") }
                    usage.seconds = start.duration(to: .now).inSeconds
                    usage.status = Turn.Status.finished.rawValue
                    if usage.samples.isEmpty, let total = value.reportedTokens {
                        usage.samples = [TokenUsage(model: value.execution.model, total: total, combined: true)]
                    }
                    try journal.save(usage)
                    return ShortReply(text: value.text, execution: value.execution, usage: usage)
                default: break
                }
            }
            try Task.checkCancellation()
            throw Problem.message("No response was received.")
        } catch {
            usage.status = Task.isCancelled ? "cancelled" : "failed"
            usage.seconds = start.duration(to: .now).inSeconds
            try journal.save(usage)
            throw error
        }
    }
}
