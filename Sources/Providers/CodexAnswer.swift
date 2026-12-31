#if os(macOS)
import Foundation

struct CodexAnswer {
    private var live = Set<String>()
    private var progress = Set<String>()
    private var received = Set<String>()
    private var finished = Set<String>()
    private var answers: [String] = []

    mutating func started(_ item: ProviderJSON) {
        guard item["type"].string == "agentMessage", let id = item["id"].string else { return }
        switch item["phase"].string {
        case "partial_answer", "final_answer": live.insert(id)
        case "commentary": progress.insert(id)
        default: break
        }
    }

    mutating func delta(_ text: String, id: String) -> String? {
        guard live.contains(id), !finished.contains(id), !text.isEmpty else { return nil }
        let prefix = received.insert(id).inserted && !answers.isEmpty ? "\n\n" : ""
        return prefix + text
    }

    mutating func completed(_ item: ProviderJSON) -> String? {
        guard item["type"].string == "agentMessage", let id = item["id"].string,
              finished.insert(id).inserted, !progress.contains(id),
              item["phase"].string != "commentary", item["moderation"]["moderated"].bool != true,
              let text = item["text"].string, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let prefix = answers.isEmpty ? "" : "\n\n"
        answers.append(text)
        return received.contains(id) ? nil : prefix + text
    }

    func result() throws -> String {
        guard !answers.isEmpty, live.isSubset(of: finished) else {
            throw ProviderError.protocolFailure("Codex returned no completed answer. Check for saved changes before retrying.")
        }
        return answers.joined(separator: "\n\n")
    }

    static func failure(_ error: ProviderJSON) -> ProviderError {
        let reason = error["codexErrorInfo"]
        switch reason.string {
        case "contextWindowExceeded":
            return .protocolFailure("The context is too long. Choose fewer passages or start a new chat.")
        case "unauthorized": return .chatGPTLoginRequired
        case "modelNotFound": return .modelRejected
        case "sessionBudgetExceeded", "usageLimitExceeded", "rateLimitExceeded":
            return .protocolFailure("Codex reached a usage limit. Check Usage for the next reset.")
        case "serverOverloaded", "policyCapacityUnavailable":
            return .transport("Codex is busy. Retry in a few minutes.")
        default:
            let connection = ["httpConnectionFailed", "responseStreamConnectionFailed", "responseStreamDisconnected", "responseTooManyFailedAttempts"]
            if connection.contains(where: { reason[$0] != .null }) {
                return .transport("The Codex connection ended early. Check for saved changes before retrying.")
            }
            return .protocolFailure("Codex stopped before completing the answer. Check for saved changes before retrying.")
        }
    }
}
#endif
