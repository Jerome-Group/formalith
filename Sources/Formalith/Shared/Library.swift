import CryptoKit
import Foundation
import Vault

extension Data {
    var digest: String { SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined() }
}

extension Saved {
    init(_ version: Revision) throws {
        let value = try Codec.decode(Record.self, version.payload)
        guard value.id == version.record else { throw Problem.message("The revision refers to another record.") }
        guard Set(value.assets).isSubset(of: Set(version.assets)) else {
            throw Problem.message("The revision is missing an attachment reference.")
        }
        try value.validate()
        self.init(record: value, revision: version.id, date: version.date, author: version.author)
    }
}

struct LibraryState: Sendable {
    var current: [UUID: Saved] = [:]
    var conflicts: [UUID: [Saved]] = [:]
    var pending: [String] = []

    init() {}

    init(_ snapshot: Snapshot) {
        pending = snapshot.pending
        for (id, version) in snapshot.current {
            do { current[id] = try Saved(version) }
            catch { pending.append("Cannot load \(id.uuidString.prefix(6)). \(error.localizedDescription)") }
        }
        for (id, versions) in snapshot.conflicts {
            do { conflicts[id] = try versions.map(Saved.init) }
            catch { pending.append("Review versions of \(id.uuidString.prefix(6)). \(error.localizedDescription)") }
        }
    }

    var all: [Saved] {
        current.values.sorted { lhs, rhs in
            lhs.date == rhs.date ? lhs.id.uuidString < rhs.id.uuidString : lhs.date > rhs.date
        }
    }
    var active: [Saved] { all.filter { !$0.record.archived } }

    func records(_ kind: Kind, goal: UUID? = nil) -> [Saved] {
        active.filter { $0.kind == kind && $0.record.belongs(to: goal) }
    }

    func results(for id: UUID) -> [(Saved, ResultRecord)] {
        active.compactMap { item in
            guard case .result(let run) = item.record.content, run.input?.record == id else { return nil }
            return (item, run)
        }.sorted { $0.1.started > $1.1.started }
    }

    func ancestry(_ id: UUID) -> [UUID] {
        var visited = Set<UUID>()
        var chain: [UUID] = []
        var next: UUID? = id
        while let currentID = next, visited.insert(currentID).inserted, let record = current[currentID] {
            chain.append(currentID)
            switch record.record.content {
            case .goal(let goal): next = goal.parent
            case .subject(let subject): next = subject.parent
            default: next = nil
            }
        }
        return chain
    }

    func validateParent(of record: Record) throws {
        let parent: UUID?
        switch record.content {
        case .goal(let goal): parent = goal.parent
        case .subject(let subject): parent = subject.parent
        default: return
        }
        if let parent, ancestry(parent).contains(record.id) {
            throw Problem.message("This move would create a loop.")
        }
    }
}

final class Library: Sendable {
    let vault: Vault
    var root: URL { vault.root }
    var id: UUID { vault.id }

    init(_ root: URL, create: Bool = false) throws {
        vault = try Vault(at: root, create: create)
    }

    func read() throws -> LibraryState { try LibraryState(vault.snapshot()) }
    func reconcile() throws -> LibraryState { try LibraryState(vault.reconcile()) }
    func merge(_ other: URL) throws -> LibraryState { try LibraryState(vault.merge(from: other)) }

    func history(_ id: UUID) throws -> [Saved] {
        try vault.history(id).map(Saved.init).sorted { $0.date > $1.date }
    }

    func dereference(_ ref: Reference) throws -> Saved {
        guard let revision = try vault.history(ref.record).first(where: { $0.id == ref.revision }) else {
            throw Problem.message("This revision has not arrived. Its reference is still saved.")
        }
        return try Saved(revision)
    }

    func get(_ id: UUID) throws -> Saved {
        guard let item = try vault.snapshot().current[id] else { throw Problem.message("Record unavailable. Check incoming revisions.") }
        return try Saved(item)
    }

    @discardableResult
    func save(_ record: Record, base: String? = nil, author: String = "You", operation: UUID = UUID()) throws -> Saved {
        try record.validate()
        if record.kind == .goal || record.kind == .subject { try read().validateParent(of: record) }
        let payload = try Codec.encode(record)
        return try Saved(vault.save(record: record.id, payload: payload, base: base, assets: record.assets,
                                    author: author, operation: operation))
    }

    @discardableResult
    func resolve(_ record: Record, heads: [String], author: String = "You") throws -> Saved {
        try record.validate()
        try read().validateParent(of: record)
        return try Saved(vault.resolve(record: record.id, heads: heads, payload: Codec.encode(record),
                                       assets: record.assets, author: author))
    }

    func data(_ value: FileValue) throws -> Data {
        switch value {
        case .text(let text): return text.utf8Data
        case .asset(let digest): return try vault.data(digest)
        }
    }

    func files(_ project: Project) throws -> [String: Data] {
        try project.validate()
        return try project.files.mapValues(data)
    }

    func readFile(_ data: Data, name: String) throws -> FileValue {
        let ext = (name as NSString).pathExtension.lowercased()
        let textFormats = ["tex","bib","cls","sty","bst","cfg","md","txt","py","sage","lean","toml","json","ipynb","csv","tsv","r","jl","tikz","ltx","def","lua","xml","yaml","yml","typ","bbl","svg"]
        if textFormats.contains(ext), let text = String(data: data, encoding: .utf8) { return .text(text) }
        return .asset(try vault.put(data))
    }
}

struct ReviewStep: Hashable, Identifiable, Sendable {
    let note: UUID
    let block: UUID
    let premise: Premise
    let changed: Reference?
    let waitingOn: [UUID]
    var id: UUID { premise.id }
    var reason: String {
        if !waitingOn.isEmpty { return "An earlier step is under review. \(premise.reason)" }
        if changed == nil { return "The cited passage is unavailable. \(premise.reason)" }
        return "The premise changed. \(premise.reason)"
    }
}

extension LibraryState {
    var reviewSteps: [ReviewStep] {
        struct Edge {
            var note: UUID
            var block: UUID
            var premise: Premise
        }
        var edges: [Edge] = []
        for item in active {
            guard case .note(let note) = item.record.content else { continue }
            for step in note.blocks {
                for premise in step.premises { edges.append(Edge(note: item.id, block: step.id, premise: premise)) }
            }
        }
        var reviews: [ReviewStep] = []
        for edge in edges {
            let ref = edge.premise.current
            let target = current[ref.record]
            let fresh: Reference?
            if let target, !target.record.archived, conflicts[ref.record] == nil {
                if ref.revision == target.revision { continue }
                if let block = ref.block, case .note(let note) = target.record.content {
                    if let new = note.blocks.first(where: { $0.id == block }) {
                        if new.text == ref.quote { continue }
                        fresh = target.reference(block: block, quote: new.text)
                    } else { fresh = nil }
                } else { fresh = target.reference(quote: target.record.text) }
            } else { fresh = nil }
            reviews.append(ReviewStep(note: edge.note, block: edge.block, premise: edge.premise, changed: fresh, waitingOn: []))
        }
        var marked = Set(reviews.map(\.id))
        var affected = Set(reviews.map(\.block))
        var added = !reviews.isEmpty
        while added {
            added = false
            for edge in edges where !marked.contains(edge.premise.id) {
                let from = edge.premise.current
                guard let source = from.block, affected.contains(source) else { continue }
                let waiting = reviews.filter { $0.note == from.record && $0.block == source }.map(\.id)
                if waiting.isEmpty { continue }
                reviews.append(ReviewStep(note: edge.note, block: edge.block, premise: edge.premise, changed: nil, waitingOn: waiting))
                affected.insert(edge.block)
                marked.insert(edge.premise.id)
                added = true
            }
        }
        return reviews
    }

    func links(for record: UUID) -> [Saved] {
        active.filter {
            if case .relation(let link) = $0.record.content {
                return link.from.record == record || link.to.record == record
            }
            return false
        }
    }
}
