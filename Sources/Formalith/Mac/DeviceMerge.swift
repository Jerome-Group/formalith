import Foundation

struct DeviceMergePolicy: Sendable {
    private var review: Bool
    private var reviewDrafts: Bool
    private var excluded: Set<UUID>

    init(_ options: AgentOptions, excluding: Set<UUID> = []) {
        review = options.access == .scoped || options.reviewChanges
        reviewDrafts = options.reviewDrafts
        excluded = excluding
    }

    func restricted(by latest: Self) -> Self {
        var result = self
        result.review = review || latest.review
        result.reviewDrafts = reviewDrafts || latest.reviewDrafts
        result.excluded.formUnion(latest.excluded)
        return result
    }

    func reconcile(_ library: Library, old: LibraryState, changed: Set<UUID>) throws {
        let state = try library.read()
        for (id, variants) in state.conflicts where changed.contains(id) {
            try Task.checkCancellation()
            guard let previous = old.current[id], let base = state.current[id], old.conflicts[id] == nil,
                  state.waiting[id] == nil, variants.contains(where: { $0.revision == previous.revision }),
                  variants.allSatisfy({ $0.kind == previous.kind && !$0.record.refers(to: excluded) }),
                  !excluded.contains(id), ![.proposal, .result, .relation].contains(previous.kind) else { continue }
            let heads = variants.map(\.revision)
            let requiresReview = review || (reviewDrafts && variants.contains { $0.record.content.note?.draft == true })
            do {
                if let choice = try Self.suggestion(in: library, previous: previous, base: base, variants: variants) {
                    if requiresReview {
                        let change = try Proposal(candidate: choice.record, target: choice.target, why: choice.reason,
                                                  role: "merge", turn: nil, heads: heads)
                        try library.save(Record(title: "Merge · " + previous.title, content: .proposal(change),
                                                goals: choice.record.goals), author: "Formalith")
                    } else {
                        try library.resolve(choice.record, heads: heads, author: "Formalith merge")
                    }
                } else if !requiresReview {
                    try Self.keepAnswers(in: library, previous: previous, base: base, versions: variants, state: state)
                    try library.resolve(previous.record, heads: heads, author: Saved.keptBothAuthor)
                }
            } catch {
                if error is CancellationError { throw error }
                if try library.read().conflicts[id]?.map(\.revision) == heads { throw error }
            }
        }
    }

    private static func suggestion(in library: Library, previous: Saved, base: Saved, variants: [Saved]) throws
        -> (record: Record, target: Reference, reason: String)? {
        if let proposal = try library.vault.proposedMerge(record: previous.id, heads: variants.map(\.revision)),
           let record = try? Codec.decode(Record.self, proposal.payload),
           record.id == previous.id, record.kind == previous.kind, (try? record.validate()) != nil,
           Set(record.assets) == Set(proposal.assets) {
            return (record, previous.ref, "Combine edits to separate fields across \(variants.count) versions.")
        }
        if let field = TextConflict(variants),
           let merged = combine(base: field.value(base), versions: variants.map(field.value)) {
            let record = try field.resolve(previous, replacement: merged, author: "Formalith merge")
            return (record, previous.reference(block: field.block, file: field.file),
                    "Combine changes to separate lines from \(variants.count) versions.")
        }
        return nil
    }

    static func combine(base: String, versions: [String]) -> String? {
        guard base.utf8.count <= 500_000, versions.count <= 12, versions.allSatisfy({ $0.utf8.count <= 500_000 }) else { return nil }
        let original = base.components(separatedBy: "\n")
        var changes: [(Range<Int>, [String])] = []
        for version in Set(versions) where version != base {
            let lines = version.components(separatedBy: "\n")
            let start = zip(original, lines).prefix(while: ==).count
            let trailing = zip(original.dropFirst(start).reversed(), lines.dropFirst(start).reversed()).prefix(while: ==).count
            let region = start..<(original.count - trailing)
            guard !changes.contains(where: { old, _ in
                old.overlaps(region) || (region.isEmpty && old.contains(start)) ||
                    (old.isEmpty && region.contains(old.lowerBound)) || old.lowerBound == start
            }) else { return nil }
            changes.append((region, Array(lines[start..<(lines.count - trailing)])))
        }
        guard !changes.isEmpty else { return nil }
        var result = original
        for (span, lines) in changes.sorted(by: { $0.0.lowerBound > $1.0.lowerBound }) {
            result.replaceSubrange(span, with: lines)
        }
        return result.joined(separator: "\n")
    }

    private static func keepAnswers(in library: Library, previous: Saved, base: Saved,
                                    versions: [Saved], state: LibraryState) throws {
        guard let current = previous.record.content.conversation, !previous.record.archived,
              let original = base.record.content.conversation, original.workspace != true else { return }
        let drafts = Dictionary(original.turns.filter(\.isSavedQuestion).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard !drafts.isEmpty else { return }
        let existing = Dictionary(current.turns.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var copied = Set<UUID>()
        for other in versions where other.revision != previous.revision && !other.record.archived {
            guard let chat = other.record.content.conversation else { continue }
            for reply in chat.turns where reply.status == .finished && !reply.answer.isEmpty {
                guard let attempt = reply.usage?.id, let draft = drafts[reply.id], let local = existing[reply.id],
                      local.status == .finished, !local.answer.isEmpty, local.answer != reply.answer,
                      [reply, local].allSatisfy({ $0.question == draft.question && $0.mode == draft.mode &&
                          $0.passage == draft.passage && $0.sketch == draft.sketch && $0.submittedExcerpt == draft.submittedExcerpt }),
                      state.admitted[attempt] == nil, state.waiting[attempt] == nil, copied.insert(attempt).inserted else { continue }
                // An interrupted transfer can replay the same receipt. It must never create another answer.
                try library.save(other.alternateAnswer(reply, id: attempt), author: other.author)
            }
        }
    }
}
