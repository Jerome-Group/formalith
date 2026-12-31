import Foundation

public struct Revision: Sendable, Equatable {
    public let id: String
    public let record: UUID
    public let payload: Data
    public let parents: [String]
    public let author: String
    public let date: Date
    public let assets: [String]
    public let operation: UUID

    public func decode<T: Decodable>(_ type: T.Type, using decoder: JSONDecoder = JSONDecoder()) throws -> T {
        try decoder.decode(type, from: payload)
    }
}

public struct Snapshot: Sendable, Equatable {
    /// A complete head or the unique common ancestor of conflicting heads.
    public let current: [UUID: Revision]
    public let conflicts: [UUID: [Revision]]
    public let waiting: [UUID: [String]]
    public let admitted: [UUID: Set<String>]
    public var pending: [String] { waiting.values.flatMap { $0 }.sorted() + transferIssues }
    public internal(set) var transferIssues: [String] = []
}

public enum VaultError: LocalizedError, Equatable {
    case invalidRoot
    case invalidWorkspace(String)
    case differentWorkspace(expected: UUID, found: UUID)
    case invalidPath(String)
    case invalidJSON
    case revisionTooLarge
    case resolutionRequiresMultipleHeads
    case invalidDigest(String)
    case missingAsset(String)
    case corruptFile(String)
    case stale(record: UUID, expected: [String], actual: [String])
    case operationReused(UUID)
    case operationPending(UUID)
    case io(path: String, code: Int32)

    public var errorDescription: String? {
        switch self {
        case .invalidRoot: "Choose a local workspace folder."
        case let .invalidWorkspace(reason): "Cannot open the workspace. \(reason)"
        case let .differentWorkspace(expected, found): "This folder belongs to workspace \(found). Expected \(expected)."
        case let .invalidPath(path): "Expected a regular managed file or folder at \(path)."
        case .invalidJSON: "The revision payload must contain one valid UTF-8 JSON value."
        case .revisionTooLarge: "The JSON revision exceeds 32 MiB. Store large content as an asset."
        case .resolutionRequiresMultipleHeads: "A resolution requires at least two distinct heads."
        case let .invalidDigest(digest): "Invalid SHA-256 digest: \(digest)."
        case let .missingAsset(digest): "The workspace is missing asset \(digest)."
        case let .corruptFile(path): "The managed file at \(path) failed validation."
        case let .stale(record, expected, actual):
            "Record \(record) changed. Expected heads \(expected); current heads are \(actual). Reload before saving."
        case let .operationReused(id): "Operation \(id) already has a different request. Use a new operation ID."
        case let .operationPending(id): "Operation \(id) is awaiting complete workspace data."
        case let .io(path, code): "Cannot access \(path). \(String(cString: strerror(code)))"
        }
    }
}

public final class Vault: @unchecked Sendable {
    public let id: UUID
    public let root: URL
    private let files: VaultFiles
    private let replicas = NSCache<NSURL, VaultFiles>()

    public init(at url: URL, create: Bool) throws {
        guard url.isFileURL else { throw VaultError.invalidRoot }
        let root = url.standardizedFileURL.resolvingSymlinksInPath()
        if create {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        }
        let files = VaultFiles(root: root)
        self.root = root
        self.files = files
        replicas.countLimit = 4
        if create {
            id = try files.locked {
                if try files.info(files.workspace) == nil {
                    let identity = WorkspaceIdentity(version: 1, id: UUID())
                    try files.publish(try JSONEncoder().encode(identity), to: files.workspace)
                }
                return try files.identity()
            }
        } else {
            id = try files.identity()
        }
    }

    public func checkpoint() throws -> VaultCheckpoint {
        try checkIdentity()
        return try VaultCheckpoint(vault: self, files: files)
    }

    public func snapshot() throws -> Snapshot {
        try checkIdentity()
        return try files.scan(workspace: id).snapshot
    }

    public func receipt(_ operation: UUID) throws -> Revision? {
        try checkIdentity()
        return try files.scan(workspace: id).receipt(operation)
    }

    public func history(_ record: UUID) throws -> [Revision] {
        try checkIdentity()
        return try files.scan(workspace: id).records[record]?.history ?? []
    }

    @discardableResult
    public func reconcile() throws -> Snapshot {
        try files.locked {
            try checkIdentity()
            return try reconcile(files.scan(workspace: id)).snapshot
        }
    }

    @discardableResult
    public func put(_ data: Data) throws -> String {
        try files.locked {
            try checkIdentity()
            let digest = VaultFiles.digest(data)
            let destination = try files.object(digest, create: true)
            try files.publish(data, to: destination, asset: true)
            try files.validateAsset(digest)
            return digest
        }
    }

    public func restoreAsset(_ bytes: Data, record: UUID, revision: String, digest: String) throws -> URL? {
        guard VaultFiles.digest(bytes) == digest else { throw VaultError.invalidDigest(digest) }
        return try files.locked {
            try checkIdentity()
            return try files.restore(bytes, for: record, at: revision, asset: digest, workspace: id)
        }
    }

    public func data(_ digest: String) throws -> Data {
        try readAsset(digest, limit: nil)
    }

    public func readAsset(_ digest: String, limit: Int?) throws -> Data {
        try checkIdentity()
        let url = try files.object(digest)
        guard let data = try files.read(url, limit: limit) else { throw VaultError.missingAsset(digest) }
        guard VaultFiles.digest(data) == digest else { throw VaultError.corruptFile(url.path) }
        return data
    }

    @discardableResult
    public func save(
        record: UUID, payload: Data, base: String?, assets: [String] = [],
        author: String = "user", operation: UUID = UUID()
    ) throws -> Revision {
        try write(
            record: record, parents: base.map { [$0] } ?? [], payload: payload,
            assets: assets, author: author, operation: operation
        )
    }

    @discardableResult
    public func resolve(
        record: UUID, heads: [String], payload: Data, assets: [String] = [],
        author: String = "user", operation: UUID = UUID()
    ) throws -> Revision {
        let parents = Array(Set(heads)).sorted()
        guard parents.count > 1 else {
            throw VaultError.resolutionRequiresMultipleHeads
        }
        return try write(
            record: record, parents: parents, payload: payload, assets: assets,
            author: author, operation: operation
        )
    }

    public func mergeAvailable(from source: URL) throws -> Snapshot {
        try mergeAvailable(from: source, deferConflicts: false)
    }

    public func proposedMerge(record: UUID, heads: [String]) throws -> (payload: Data, assets: [String])? {
        try checkIdentity()
        let history = try files.scan(workspace: id).records[record]
        let actual = history?.heads.map(\.id) ?? []
        guard actual == heads.sorted() else { throw VaultError.stale(record: record, expected: heads, actual: actual) }
        guard let change = try history?.automaticMerge() else { return nil }
        return (change.payload, change.assets)
    }

    func mergeAvailable(from source: URL, deferConflicts: Bool) throws -> Snapshot {
        guard source.isFileURL else { throw VaultError.invalidRoot }
        let remoteRoot = source.standardizedFileURL.resolvingSymlinksInPath()
        if root == remoteRoot { return try reconcile() }
        let key = remoteRoot as NSURL
        let remote = replicas.object(forKey: key) ?? VaultFiles(root: remoteRoot)
        replicas.setObject(remote, forKey: key)

        let found = try remote.identity()
        guard found == id else { throw VaultError.differentWorkspace(expected: id, found: found) }
        let incoming = try remote.inventory(workspace: id)
        let objects = try remote.objectInventory()
        return try files.locked {
            try checkIdentity()
            if deferConflicts {
                let current = try files.scan(workspace: id)
                for (record, arrivals) in incoming.records {
                    let known = current.records[record]?.admitted ?? [:]
                    let added = arrivals.filter { known[$0.id] == nil }
                    let combined = RecordHistory(Array(known.values) + added, unavailable: [:])
                    guard combined.heads.count > 1 else { continue }
                    for head in combined.heads where known[head.id] == nil {
                        try files.deferResolution(of: head)
                    }
                }
            }
            var transferIssues = objects.issues
            for digest in objects.digests {
                do {
                    let origin = try remote.object(digest)
                    let destination = try files.object(digest, create: true)
                    if try files.info(destination) == nil {
                        try files.copyAsset(from: origin, digest: digest, to: destination)
                    }
                } catch {
                    transferIssues.append(error.localizedDescription)
                }
            }
            for revision in incoming.records.values.flatMap({ $0 }).sorted(by: { $0.id < $1.id }) {
                do {
                    let sourceURL = try remote.revision(revision.record, revision.id)
                    let destination = try files.revision(revision.record, revision.id, create: true)
                    guard try files.info(destination) == nil else { continue }
                    guard let bytes = try remote.read(sourceURL, limit: VaultFiles.revisionLimit),
                          VaultFiles.digest(bytes) == revision.id else {
                        throw VaultError.corruptFile(sourceURL.path)
                    }
                    try files.publish(bytes, to: destination)
                } catch {
                    transferIssues.append(error.localizedDescription)
                }
            }
            let graph = try files.scan(workspace: id)
            let local = try (deferConflicts ? graph : reconcile(graph)).snapshot
            return Snapshot(
                current: local.current, conflicts: local.conflicts,
                waiting: local.waiting, admitted: local.admitted, transferIssues: Array(Set(incoming.issues.values.flatMap { $0 } + transferIssues)).sorted()
            )
        }
    }

    public func verifyIntegrity() throws -> [String] {
        try checkIdentity()
        let issues = try files.auditObjects()
        let graph = try files.scan(workspace: id, verify: true)
        return Array(Set(graph.snapshot.pending + issues)).sorted()
    }

    private func checkIdentity() throws {
        let found = try files.identity()
        guard found == id else { throw VaultError.differentWorkspace(expected: id, found: found) }
    }

    private func write(
        record: UUID, parents: [String], payload: Data, assets: [String], author: String, operation: UUID
    ) throws -> Revision {
        guard payload.count <= VaultFiles.revisionLimit else { throw VaultError.revisionTooLarge }
        guard (try? JSONValue(payload)) != nil else { throw VaultError.invalidJSON }
        for digest in parents + assets where !VaultFiles.isDigest(digest) {
            throw VaultError.invalidDigest(digest)
        }
        let assetSet = Array(Set(assets)).sorted()
        return try files.locked {
            try checkIdentity()
            let graph = try files.scan(workspace: id)
            if let previous = try graph.receipt(operation) {
                guard previous.record == record, previous.parents == parents, previous.payload == payload,
                      previous.assets == assetSet, previous.author == author else {
                    throw VaultError.operationReused(operation)
                }
                return previous
            }
            let actual = graph.records[record]?.heads.map(\.id) ?? []
            guard parents == actual else { throw VaultError.stale(record: record, expected: parents, actual: actual) }
            for digest in assetSet { try files.validateAsset(digest) }
            return try files.publishRevision(
                workspace: id, record: record, parents: parents, payload: payload,
                assets: assetSet, author: author, operation: operation, date: Date()
            )
        }
    }

    private func reconcile(_ graph: RevisionGraph) throws -> RevisionGraph {
        var result = graph
        for record in graph.records.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard var revisions = graph.records[record],
                  let change = try revisions.automaticMerge(),
                  try !revisions.heads.contains(where: files.awaitsResolution) else { continue }
            do {
                let merge = try files.publishRevision(
                    workspace: id, record: record, parents: revisions.heads.map(\.id),
                    payload: change.payload, assets: change.assets,
                    author: "Formalith merge", operation: change.operation, date: change.date
                )
                revisions.admit(merge)
                result.records[record] = revisions
            } catch VaultError.revisionTooLarge {
                continue
            }
        }
        return result
    }
}
