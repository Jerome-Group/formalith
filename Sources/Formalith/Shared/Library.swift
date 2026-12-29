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
        self.init(record: value, revision: version.id, date: version.date, author: version.author, parents: version.parents)
    }
}

struct LibraryState: Sendable {
    var current: [UUID: Saved] = [:]
    var admitted: [UUID: Set<String>] = [:]
    var conflicts: [UUID: [Saved]] = [:]
    var pending: [String] = []
    var waiting: [UUID: [String]] = [:]
    var citationReviews: [CitationChange] = []
    var refreshedKeys: [String] = []

    init() {}

    init(_ snapshot: Snapshot) {
        admitted = snapshot.admitted
        pending = snapshot.pending
        waiting = snapshot.waiting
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

    func available(_ ref: Reference) -> Bool {
        current[ref.record]?.revision == ref.revision || admitted[ref.record]?.contains(ref.revision) == true
    }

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
    func reconcile() throws -> LibraryState { try refreshReferences(in: LibraryState(vault.reconcile())) }
    func merge(_ other: URL) throws -> LibraryState { try refreshReferences(in: LibraryState(vault.merge(from: other))) }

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
    func resolve(_ record: Record, heads: [String], author: String = "You", operation: UUID = UUID()) throws -> Saved {
        try record.validate()
        try read().validateParent(of: record)
        return try Saved(vault.resolve(record: record.id, heads: heads, payload: Codec.encode(record),
                                       assets: record.assets, author: author, operation: operation))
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

    static func decodeText(_ data: Data, name: String) -> String? {
        let ext = (name as NSString).pathExtension.lowercased()
        let textFormats = ["tex","bib","cls","sty","bst","cfg","md","txt","py","sage","lean","toml","json","ipynb","csv","tsv","r","jl","tikz","ltx","def","lua","xml","yaml","yml","typ","bbl","svg"]
        guard textFormats.contains(ext) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func readFile(_ data: Data, name: String) throws -> FileValue {
        if let text = Self.decodeText(data, name: name) { return .text(text) }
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

struct CitationChange: Hashable, Identifiable, Sendable {
    var manuscript: Reference
    var citation: Project.Citation
    var latest: Reference
    var reason: String
    var replacement: String
    var file: String?
    var id: UUID { citation.id }
}

extension Library {
    private func refreshReferences(in incoming: LibraryState) throws -> LibraryState {
        var state = incoming
        let eligible = incoming.records(.manuscript)
        for manuscript in eligible where incoming.conflicts[manuscript.id] == nil {
            guard case .project(var project) = manuscript.record.content else { continue }
            var held: [CitationChange] = []
            var updated: [String] = []
            for (i, cite) in project.citations.enumerated() where cite.pinned != true {
                let ref = cite.current
                guard let item = incoming.current[ref.record], item.revision != ref.revision,
                      !item.record.archived, incoming.conflicts[item.id] == nil,
                      case .source(let source) = item.record.content else { continue }
                let entry = source.bibtex(title: item.title, key: cite.key)
                var check = CitationChange(manuscript: manuscript.ref, citation: cite, latest: item.ref,
                                           reason: "The earlier source has not arrived.", replacement: entry)
                guard let old = try? dereference(ref), case .source(let previous) = old.record.content else {
                    held.append(check)
                    continue
                }
                let sameBytes = source.original != nil && previous.original == source.original
                let sameDOI = previous.doi.nonempty != nil && source.doi.lowercased() == previous.doi.lowercased()
                let identityChanged = !sameDOI && previous.doi.nonempty != nil && source.doi.nonempty != nil
                let editionChanged = previous.edition.nonempty != nil && previous.edition != source.edition
                let oldEntry = previous.bibtex(title: old.title, key: cite.key)
                let changedCopy = previous.original != source.original && previous.original != nil
                if oldEntry == entry && !changedCopy { continue }
                check.file = project.managedBibliography(for: cite.key, entry: oldEntry)
                if identityChanged || editionChanged || changedCopy || !(sameBytes || sameDOI) {
                    check.reason = "Confirm that this source still supports the passage. Its edition, original or identifying metadata changed."
                } else if let file = check.file, let text = project.files[file]?.text {
                    project.files[file] = .text(text.replacingOccurrences(of: oldEntry, with: entry))
                    project.citations[i].metadata = item.ref
                    updated.append(cite.key)
                    continue
                } else {
                    check.reason = "The bibliography entry was moved, duplicated or edited. Compare it before changing the manuscript."
                }
                held.append(check)
            }
            if !updated.isEmpty {
                var record = manuscript.record
                record.content = .project(project)
                let revised = try save(record, base: manuscript.revision, author: "Bibliography")
                state.current[revised.id] = revised
                for i in held.indices { held[i].manuscript = revised.ref }
                state.refreshedKeys += updated
            }
            state.citationReviews += held
        }
        return state
    }

    func decideCitation(_ check: CitationChange, update: Bool) throws -> Saved {
        let manuscript = try get(check.manuscript.record)
        var record = manuscript.record
        guard manuscript.revision == check.manuscript.revision, case .project(var project) = record.content,
              let index = project.citations.firstIndex(of: check.citation) else {
            throw Problem.message("The manuscript changed. Check for new versions first.")
        }
        if update {
            let item = try get(check.latest.record)
            let old = try dereference(check.citation.current)
            guard item.revision == check.latest.revision, case .source(let source) = item.record.content,
                  case .source(let prior) = old.record.content else { throw Problem.message("The reference changed. Check for new versions first.") }
            let before = prior.bibtex(title: old.title, key: check.citation.key)
            let after = source.bibtex(title: item.title, key: check.citation.key)
            guard let file = project.managedBibliography(for: check.citation.key, entry: before),
                  let text = project.files[file]?.text else { throw Problem.message("Keep the edited bibliography or update its entry by hand.") }
            project.files[file] = .text(text.replacingOccurrences(of: before, with: after))
            project.citations[index].metadata = item.ref
        } else {
            project.citations[index].pinned = true
        }
        record.content = .project(project)
        return try save(record, base: manuscript.revision)
    }
}
