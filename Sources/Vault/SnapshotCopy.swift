import Foundation

public struct WorkspaceStorage: Codable, Equatable, Sendable {
    public let records: Int
    public let revisions: Int
    public let revisionBytes: Int64
    public let objects: Int
    public let objectBytes: Int64
    public let unreferenced: Int64
    public let pending: [String]
    public let conflicts: Int
}

extension Vault {
    public func storage() throws -> WorkspaceStorage {
        let files = VaultFiles(root: root)
        guard try files.identity() == id else { throw VaultError.invalidRoot }
        let graph = try files.scan(workspace: id)
        let referenced = Set(graph.allRevisions.flatMap(\.assets))
        let inventory = try files.objectInventory()
        var sizes: Int64 = 0, assets: Int64 = 0, unused: Int64 = 0
        for revision in graph.allRevisions {
            try Task.checkCancellation()
            sizes += try files.info(files.revision(revision.record, revision.id))?.st_size ?? 0
        }
        for digest in inventory.digests {
            try Task.checkCancellation()
            let size = try files.info(files.object(digest))?.st_size ?? 0
            assets += size
            if !referenced.contains(digest) { unused += size }
        }
        let snapshot = graph.snapshot
        return WorkspaceStorage(records: graph.records.count, revisions: graph.allRevisions.count, revisionBytes: sizes,
                                objects: inventory.digests.count, objectBytes: assets, unreferenced: unused,
                                pending: snapshot.pending + inventory.issues, conflicts: snapshot.conflicts.count)
    }

    /// Captures immutable files at one revision inventory. Incoming changes can be merged separately.
    public func copy(to destination: URL, referencedOnly: Bool = false,
                     retaining select: ((Snapshot, [Revision]) throws -> Set<UUID>)? = nil) throws -> WorkspaceStorage {
        let manager = FileManager.default
        let target = destination.standardizedFileURL.resolvingSymlinksInPath()
        guard target.isFileURL, !manager.fileExists(atPath: target.path),
              !target.path.hasPrefix(root.path + "/") else {
            throw VaultError.invalidWorkspace("Choose a new destination outside this workspace.")
        }
        let source = VaultFiles(root: root)
        guard try source.identity() == id, let identity = try source.read(source.workspace, limit: 4096) else {
            throw VaultError.invalidRoot
        }
        let graph = try source.scan(workspace: id)
        let inventory = try source.objectInventory()
        if let issue = (graph.snapshot.pending + inventory.issues).first {
            throw VaultError.invalidWorkspace("Wait for a complete workspace before copying. " + issue)
        }
        let revisions: [Revision]
        if let select {
            let ids = try select(graph.snapshot, graph.allRevisions)
            guard !ids.isEmpty, ids.isSubset(of: Set(graph.records.keys)) else {
                throw VaultError.invalidWorkspace("Select at least one available record to copy.")
            }
            revisions = graph.allRevisions.filter { ids.contains($0.record) }
        } else {
            revisions = graph.allRevisions
        }
        let digests = referencedOnly || select != nil ? Set(revisions.flatMap(\.assets)) : Set(inventory.digests)
        let staging = target.deletingLastPathComponent().appendingPathComponent(".formalith-backup-\(UUID())")
        try manager.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: staging) }
        let output = VaultFiles(root: staging)
        for digest in digests.sorted() {
            try Task.checkCancellation()
            try output.copyAsset(from: source.object(digest), digest: digest, to: output.object(digest, create: true))
        }
        for revision in revisions {
            try Task.checkCancellation()
            let file = try source.revision(revision.record, revision.id)
            guard let bytes = try source.read(file, limit: VaultFiles.revisionLimit), VaultFiles.digest(bytes) == revision.id else {
                throw VaultError.corruptFile(file.path)
            }
            try output.publish(bytes, to: output.revision(revision.record, revision.id, create: true))
        }
        try output.publish(identity, to: output.workspace)
        let copied = try Vault(at: staging, create: false)
        let restored = try output.scan(workspace: id, verify: true)
        guard copied.id == id, restored.snapshot.pending.isEmpty, restored.allRevisions == revisions,
              try Set(output.objectInventory().digests) == digests else { throw VaultError.corruptFile(staging.path) }
        let verified = try copied.storage()
        try Task.checkCancellation()
        try manager.moveItem(at: staging, to: target)
        return verified
    }
}
