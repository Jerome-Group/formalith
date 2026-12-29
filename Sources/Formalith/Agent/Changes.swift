import Foundation
import Vault

extension Proposal {
    init(candidate record: Record, target: Reference?, why: String, role: String, turn: UUID?, heads: [String] = []) throws {
        try record.validate()
        self.init(target: target, title: record.title,
                  change: record.content.project.flatMap { $0.files[target?.file ?? $0.root]?.text } ?? record.content.goal?.summaryWithPath ?? record.text,
                  explanation: why, turn: turn, heads: heads, role: role,
                  candidate: String(decoding: try Codec.encode(record), as: UTF8.self), attachments: record.assets)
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

    @discardableResult
    func review(_ item: Saved, accept: Bool) throws -> Saved? {
        guard case .proposal(var proposal) = item.record.content, proposal.state == .waiting,
              try get(item.id).revision == item.revision else { throw Problem.message("This review changed or already ended.") }
        var applied: Saved?
        if accept {
            let candidate = try proposal.proposedRecord()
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
    var requests: [Transport] = []
    var actions: [String] = []

    struct Transport: Codable, Sendable {
        var boundary: String
        var data: String
    }
}
