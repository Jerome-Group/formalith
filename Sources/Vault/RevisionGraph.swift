import CryptoKit
import Foundation

struct RevisionGraph {
    var records: [UUID: RecordHistory] = [:]
    let allRevisions: [Revision]
    private let pending: [UUID: [String]]

    init(found: [UUID: [Revision]], fileIssues: [UUID: [String]], unavailable: [String: String]) {
        allRevisions = found.values.flatMap { $0 }.sorted { $0.id < $1.id }
        var pending = fileIssues
        for (record, candidates) in found {
            let history = RecordHistory(candidates, unavailable: unavailable)
            records[record] = history
            for candidate in candidates where history.admitted[candidate.id] == nil {
                let waiting = candidate.parents.filter { history.admitted[$0] == nil }
                    .map { "parent \($0)" } + candidate.assets.compactMap { unavailable[$0] }
                pending[record, default: []].append("Revision \(candidate.id) is pending. \(waiting.joined(separator: " "))")
            }
        }
        self.pending = pending.mapValues { $0.sorted() }
    }

    func receipt(_ operation: UUID) throws -> Revision? {
        let matches = allRevisions.filter { $0.operation == operation }
        guard let first = matches.first else { return nil }
        guard matches.allSatisfy({ $0.record == first.record && $0.payload == first.payload && $0.parents == first.parents &&
                                    $0.assets == first.assets && $0.author == first.author }) else {
            throw VaultError.operationReused(operation)
        }
        guard let admitted = matches.first(where: { records[$0.record]?.admitted[$0.id] != nil }) else {
            throw VaultError.operationPending(operation)
        }
        return admitted
    }

    var snapshot: Snapshot {
        var current: [UUID: Revision] = [:]
        var conflicts: [UUID: [Revision]] = [:]
        for (record, revisions) in records {
            let heads = revisions.heads
            if heads.count > 1 {
                conflicts[record] = heads
                current[record] = revisions.commonAncestor()
            } else {
                current[record] = heads.first
            }
        }
        return Snapshot(current: current, conflicts: conflicts, waiting: pending, admitted: records.mapValues { Set($0.admitted.keys) })
    }
}

struct RecordHistory {
    private(set) var admitted: [String: Revision] = [:]
    private var headIDs: Set<String> = []
    private var admissionOrder: [Revision] = []

    var heads: [Revision] { headIDs.sorted().compactMap { admitted[$0] } }
    var history: [Revision] { Array(admissionOrder.reversed()) }

    init(_ candidates: [Revision], unavailable: [String: String]) {
        var children: [String: [Revision]] = [:]
        var unmetParents: [String: Int] = [:]
        var ready: [Revision] = []
        for revision in candidates where revision.assets.allSatisfy({ unavailable[$0] == nil }) {
            if revision.parents.isEmpty {
                ready.append(revision)
                continue
            }
            unmetParents[revision.id] = revision.parents.count
            for parent in revision.parents { children[parent, default: []].append(revision) }
        }

        var index = 0
        while index < ready.count {
            let revision = ready[index]
            index += 1
            admit(revision)
            for child in children[revision.id, default: []] {
                unmetParents[child.id, default: 0] -= 1
                if unmetParents[child.id] == 0 { ready.append(child) }
            }
        }
    }

    mutating func admit(_ revision: Revision) {
        admitted[revision.id] = revision
        admissionOrder.append(revision)
        headIDs.subtract(revision.parents)
        headIDs.insert(revision.id)
    }

    func commonAncestor() -> Revision? {
        let roots = headIDs.sorted()
        guard let first = roots.first else { return nil }
        var shared = ancestors(of: first)
        for root in roots.dropFirst() {
            shared.formIntersection(ancestors(of: root))
        }
        let covered = Set(shared.flatMap { admitted[$0]?.parents ?? [] })
        let maximal = shared.subtracting(covered)
        guard maximal.count == 1, let id = maximal.first else { return nil }
        return admitted[id]
    }

    private func ancestors(of id: String) -> Set<String> {
        var visited: Set<String> = []
        var stack = [id]
        while let next = stack.popLast() {
            if visited.insert(next).inserted {
                stack.append(contentsOf: admitted[next]?.parents ?? [])
            }
        }
        return visited
    }

    struct AutomaticMerge {
        let payload: Data
        let assets: [String]
        let operation: UUID
        let date: Date
    }

    func automaticMerge() throws -> AutomaticMerge? {
        let heads = heads
        guard heads.count > 1, let first = heads.first else { return nil }
        let base = commonAncestor()
        let payload: Data
        let variants = try heads.map { try JSONValue($0.payload) }
        if variants.allSatisfy({ $0 == variants.first }) {
            payload = first.payload
        } else {
            guard let base,
                  let combined = JSONValue.merge(base: try JSONValue(base.payload), variants: variants) else { return nil }
            payload = try combined.encoded()
        }
        guard let assets = mergeAssets(base: base?.assets, heads: heads) else { return nil }

        var bytes = Array(SHA256.hash(data: Data(("formalith-merge-1:" + heads.map(\.id).joined()).utf8)))
        bytes[6] = (bytes[6] & 0x0f) | 0x80
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        let operation = UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
        return AutomaticMerge(
            payload: payload, assets: assets, operation: operation, date: heads.map(\.date).max() ?? first.date
        )
    }

    private func mergeAssets(base: [String]?, heads: [Revision]) -> [String]? {
        let variants = Set(heads.map(\.assets))
        if variants.count == 1 { return variants.first }
        guard let base else { return nil }
        let changed = variants.subtracting([base])
        if changed.count == 1 { return changed.first }
        guard changed.allSatisfy({ Set(base).isSubset(of: $0) }) else { return nil }
        return Set(changed.flatMap { $0 }).sorted()
    }
}
