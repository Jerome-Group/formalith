import Foundation
import Providers
import Vault

extension Proposal {
    init(candidate record: Record, target: Reference?, why: String, role: String, turn: UUID?, heads: [String] = []) throws {
        try record.validate()
        self.init(target: target, title: record.title,
                  change: record.content.project.flatMap { $0.files[target?.file ?? $0.root]?.text } ?? record.content.goal?.summaryWithPath ?? record.text,
                  explanation: why, turn: turn, heads: heads, role: role,
                  candidate: String(decoding: try Codec.encode(record), as: UTF8.self), attachments: record.assets)
    }

    struct Obstacle {
        let message: String
        var requiredReview: UUID?
    }

    func obstacle(in state: LibraryState) -> Obstacle? {
        guard self.state == .waiting else { return nil }
        if let target {
            let versions = state.conflicts[target.record] ?? []
            if state.waiting[target.record] != nil {
                return Obstacle(message: "Waiting for files. Check the folder again before accepting.")
            }
            if !heads.isEmpty {
                guard Set(versions.map(\.revision)) == Set(heads) else {
                    return Obstacle(message: "The versions have changed. Compare them again before merging.")
                }
            } else if !versions.isEmpty || state.current[target.record]?.revision != target.revision {
                return Obstacle(message: "Outdated. A newer edit or a conflict needs attention. Copy only the parts you still want.")
            }
        }
        if let ref = proposedPremise?.reference, state.current[ref.record]?.revision != ref.revision ||
            state.conflicts[ref.record] != nil || state.waiting[ref.record] != nil {
            return Obstacle(message: "The premise changed. Review the evidence again before linking the step.")
        }
        guard turn != nil, let candidate = try? proposedRecord() else { return nil }
        return requiredParent(of: candidate, in: state)
    }

    func requiredParent(of candidate: Record, in state: LibraryState) -> Obstacle? {
        guard let turn else { return nil }
        let parents = [candidate.content.subject?.parent, candidate.content.goal?.parent].compactMap { $0 }
        let dependencies = Set(candidate.goals + candidate.subjects + parents)
        guard !dependencies.isEmpty else { return nil }
        for other in state.records(.proposal) {
            guard let previous = other.record.content.proposal, previous.turn == turn, previous.target == nil,
                  let dependency = try? previous.proposedRecord(), dependencies.contains(dependency.id),
                  state.current[dependency.id]?.record.archived != false else { continue }
            let waiting = previous.state == .waiting
            return Obstacle(message: waiting ? "Review \(dependency.title) first." : "\(dependency.title) is unavailable. Ask for this work again under a different goal.",
                            requiredReview: waiting ? other.id : nil)
        }
        return nil
    }

    func proposedRecord() throws -> Record {
        guard let candidate else { throw Problem.message("The proposed content is unavailable.") }
        let record = try Codec.decode(Record.self, candidate.utf8Data)
        try record.validate()
        guard record.kind != .proposal, record.kind != .result, record.kind != .conversation,
              target == nil || target?.record == record.id else { throw Problem.message("Mismatched change target.") }
        return record
    }
}

extension Library {
    func submit(_ candidate: Record, target: Reference?, explanation: String, role: String, turn: UUID?,
                review: Bool, author: String = "Agent") throws -> Saved {
        try Task.checkCancellation()
        if role == "premise" { try checkPremise(candidate, target: target) }
        var why = explanation
        if !review {
            do {
                return try save(candidate, base: target?.revision, author: author)
            } catch VaultError.stale {
                why = "Your work changed before this edit could be saved. " + explanation
            }
        }
        let proposal = try Proposal(candidate: candidate, target: target, why: why, role: role, turn: turn)
        return try save(Record(title: candidate.title, content: .proposal(proposal), goals: candidate.goals), author: author)
    }

    private func checkPremise(_ candidate: Record, target: Reference?) throws {
        let state = try read()
        guard let target, let block = target.block, let owner = state.current[target.record],
              owner.revision == target.revision, state.conflicts[target.record] == nil, state.waiting[target.record] == nil,
              let binding = candidate.content.note?.blocks.first(where: { $0.id == block })?.premises.last,
              let fresh = try? state.bindingPremise(to: owner, block: block, reference: binding.reference, reason: binding.reason,
                                                    requirement: binding.requirement, id: binding.id),
              fresh == candidate else {
            throw Problem.message("The step, premise or assumptions changed. Review the current evidence before linking them.")
        }
    }

    @discardableResult
    func review(_ item: Saved, accept: Bool) throws -> Saved? {
        guard case .proposal(var proposal) = item.record.content, proposal.state == .waiting,
              try get(item.id).revision == item.revision else { throw Problem.message("This review changed or already ended.") }
        var applied: Saved?
        if accept {
            let candidate = try proposal.proposedRecord()
            if proposal.role == "premise" { try checkPremise(candidate, target: proposal.target) }
            if proposal.turn != nil, let issue = proposal.requiredParent(of: candidate, in: try read()) {
                throw Problem.message(issue.message)
            }
            if let target = proposal.target {
                let original = try dereference(target)
                guard original.kind == candidate.kind else { throw Problem.message("The proposed record type changed.") }
            }
            if proposal.heads.isEmpty {
                applied = try save(candidate, base: proposal.target?.revision, author: "Accepted suggestion", operation: item.id)
            } else {
                applied = try resolve(candidate, heads: proposal.heads, author: "Accepted merge")
            }
        }
        proposal.state = accept ? .accepted : .declined
        var record = item.record
        record.content = .proposal(proposal)
        try save(record, base: item.revision)
        return applied
    }
}

struct TaskGrant: Hashable, Sendable {
    let operation: String
    let record: UUID
    let revision: String
    let path: String
}

struct Addition: Identifiable, Sendable {
    let id = UUID()
    let task: UUID
    let grant: TaskGrant
    let title: String
    let reason: String
    var code: String?
}

struct AgentHooks: Sendable {
    var progress: @Sendable (String) async -> Void = { _ in }
    var delta: @Sendable (String) async -> Void = { _ in }
    var approve: @Sendable (Addition) async -> Bool = { _ in false }
    var prepare: @Sendable () async throws -> Void = {}
    var changed: @Sendable (Saved) async -> Void = { _ in }
    var settings: @Sendable () -> AgentOptions = { AgentOptions.load() }
}

struct AgentTrace: Codable, Sendable {
    var turn: UUID
    var manifest: ContextManifest
    var access: String
    var reviewChanges: Bool
    var reviewDrafts: Bool
    var requested: Provider?
    var execution: Provider?
    var requests: [Transport] = []

    struct Provider: Codable, Sendable {
        var route: String
        var billing: String
        var account: String?
        var client: String?
        var model: String?
        var effort: String?
        var session: String?
        var turn: String?

        init(_ route: ProviderRoute, model: String?, effort: String?) {
            switch route {
            case .codexChatGPT:
                self.route = "Installed Codex"
                billing = "ChatGPT account"
            case .openAICompatible(let endpoint):
                self.route = "API · " + (endpoint.baseURL.host ?? "Unknown host")
                billing = "Separate API billing"
            }
            self.model = model
            self.effort = effort
        }

        init(_ reported: ProviderExecution) {
            self.init(reported.route, model: reported.model, effort: reported.effort)
            account = reported.accountLabel
            client = reported.clientVersion
            session = reported.sessionID
            turn = reported.turnID
        }
    }
    var actions: [String] = []

    struct Transport: Codable, Sendable {
        var boundary: String
        var data: String
    }
}
