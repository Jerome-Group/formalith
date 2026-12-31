import CryptoKit
import Foundation

extension Vault {
    /// The destination must be new. Callers expose it only after the first verified exchange.
    public static func makeReplica(of id: UUID, at root: URL) throws -> Vault {
        guard root.isFileURL else { throw VaultError.invalidRoot }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let files = VaultFiles(root: root)
        try files.publish(JSONEncoder().encode(WorkspaceIdentity(version: 1, id: id)), to: files.workspace)
        return try Vault(at: root, create: false)
    }
}

public struct VaultPart: Codable, Hashable, Sendable {
    public let record: UUID?
    public let digest: String
    public let size: Int64

    fileprivate func location(in files: VaultFiles, create: Bool = false) throws -> URL {
        if let record { return try files.revision(record, digest, create: create) }
        return try files.object(digest, create: create)
    }
}

/// A fixed set of immutable revisions and only the assets reachable from that history.
public struct VaultCheckpoint: Sendable {
    public static let maximumParts = 250_000
    private static let chunk = 512 * 1024
    private static let maximumBytes: Int64 = 16 << 30
    public let stamp: String
    public let parts: [VaultPart]
    private let members: Set<VaultPart>
    private let vault: Vault
    private let revisions: [Revision]

    init(vault: Vault, files: VaultFiles) throws {
        let graph = try files.scan(workspace: vault.id)
        guard graph.snapshot.pending.isEmpty else { throw TransferFailure.incomplete }
        self.vault = vault
        revisions = graph.allRevisions
        var result: [VaultPart] = []
        var objects: Set<String> = []
        var hash = SHA256()
        hash.update(data: Data(vault.id.uuidString.utf8))
        for revision in revisions {
            try Task.checkCancellation()
            hash.update(data: Data(revision.id.utf8))
            guard let size = try files.info(files.revision(revision.record, revision.id))?.st_size else {
                throw TransferFailure.incomplete
            }
            result.append(VaultPart(record: revision.record, digest: revision.id, size: size))
            objects.formUnion(revision.assets)
        }
        for object in objects.sorted() {
            guard let size = try files.info(files.object(object))?.st_size else { throw TransferFailure.incomplete }
            result.append(VaultPart(record: nil, digest: object, size: size))
        }
        guard result.count <= Self.maximumParts else { throw TransferFailure.limit }
        stamp = VaultFiles.hex(hash.finalize())
        parts = result
        members = Set(result)
    }

    public enum TransferFailure: Error { case incomplete, limit, duplicate, noSpace }

    public func missing(from remote: [VaultPart]) throws -> [VaultPart] {
        guard remote.count <= Self.maximumParts else { throw TransferFailure.limit }
        var keys: Set<String> = []
        var total: Int64 = 0
        var missing: [VaultPart] = []
        for part in remote {
            guard VaultFiles.isDigest(part.digest), part.size >= 0,
                  part.record == nil || (1...Int64(VaultFiles.revisionLimit)).contains(part.size) else {
                throw TransferFailure.incomplete
            }
            let key = (part.record == nil ? "asset:" : "revision:") + part.digest
            guard keys.insert(key).inserted else { throw TransferFailure.duplicate }
            if !members.contains(part) {
                guard part.size <= Self.maximumBytes - total else { throw TransferFailure.limit }
                total += part.size
                missing.append(part)
            }
        }
        return missing
    }

    public func send(_ requested: [VaultPart], write: @Sendable (Data) async throws -> Void) async throws {
        guard requested.count <= members.count, Set(requested).count == requested.count,
              members.isSuperset(of: requested) else { throw TransferFailure.incomplete }
        let source = VaultFiles(root: vault.root)
        guard try source.identity() == vault.id else { throw VaultError.invalidRoot }
        for part in requested {
            try Task.checkCancellation()
            let url = try part.location(in: source)
            guard let input = try source.openFile(url) else { throw TransferFailure.incomplete }
            defer { try? input.close() }
            var remaining = part.size
            while remaining > 0 {
                try Task.checkCancellation()
                let count = min(Self.chunk, Int(remaining))
                guard let bytes = try input.read(upToCount: count), !bytes.isEmpty else { throw TransferFailure.incomplete }
                try await write(bytes)
                remaining -= Int64(bytes.count)
            }
        }
    }

    public func receive(_ incoming: [VaultPart], validate: @Sendable (Revision) throws -> Void = { _ in },
                        read: @Sendable (Int) async throws -> Data) async throws {
        guard !incoming.isEmpty else { return }
        guard try missing(from: incoming) == incoming else { throw TransferFailure.duplicate }
        let manager = FileManager.default
        let total = incoming.reduce(Int64(0)) { $0 + $1.size }
        let stage = manager.temporaryDirectory.appendingPathComponent("Formalith-incoming-" + UUID().uuidString)
        for root in [manager.temporaryDirectory, vault.root] {
            if let space = try manager.attributesOfFileSystem(forPath: root.path)[.systemFreeSize] as? NSNumber,
               space.int64Value < total * 2 { throw TransferFailure.noSpace }
        }
        _ = try Vault.makeReplica(of: vault.id, at: stage)
        defer { try? manager.removeItem(at: stage) }
        let files = VaultFiles(root: stage)
        for part in incoming {
            try Task.checkCancellation()
            let target = try part.location(in: files, create: true)
            guard manager.createFile(atPath: target.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw TransferFailure.noSpace
            }
            let handle = try FileHandle(forWritingTo: target)
            var hash = SHA256()
            var remaining = part.size
            while remaining > 0 {
                try Task.checkCancellation()
                let count = min(Self.chunk, Int(remaining))
                let chunk = try await read(count)
                guard chunk.count == count else { throw TransferFailure.incomplete }
                hash.update(data: chunk)
                try handle.write(contentsOf: chunk)
                remaining -= Int64(count)
            }
            try handle.close()
            guard VaultFiles.hex(hash.finalize()) == part.digest else { throw TransferFailure.incomplete }
        }
        let additions = try files.inventory(workspace: vault.id, verify: true)
        let arrived = additions.records.values.flatMap { $0 }
        guard additions.issues.isEmpty, arrived.count == incoming.filter({ $0.record != nil }).count else {
            throw TransferFailure.incomplete
        }
        let newAssets = Set(incoming.filter { $0.record == nil }.map(\.digest))
        let needed = Set(arrived.flatMap(\.assets))
        let existing = Set(parts.filter { $0.record == nil }.map(\.digest))
        guard needed.subtracting(existing) == newAssets else { throw TransferFailure.incomplete }
        for revision in arrived { try validate(revision) }
        let combined = RevisionGraph(found: Dictionary(grouping: revisions + arrived, by: \.record),
                                     fileIssues: [:], unavailable: [:])
        guard combined.snapshot.pending.isEmpty else { throw TransferFailure.incomplete }
        var receipts: [UUID: Revision] = [:]
        for revision in combined.allRevisions {
            if let saved = receipts.updateValue(revision, forKey: revision.operation) {
                guard saved.payload == revision.payload, saved.record == revision.record, saved.author == revision.author,
                      saved.assets == revision.assets, saved.parents == revision.parents else {
                    throw VaultError.operationReused(revision.operation)
                }
            }
        }
        try Task.checkCancellation()
        let merged = try vault.mergeAvailable(from: stage, deferConflicts: true)
        guard merged.pending.isEmpty else { throw TransferFailure.incomplete }
    }
}
