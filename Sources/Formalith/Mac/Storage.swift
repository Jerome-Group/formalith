import Darwin
import Foundation
import Vault

struct StorageReport: Codable, Sendable {
    let saved: WorkspaceStorage
    let searchCacheBytes: Int64

    init(_ library: Library) throws {
        saved = try library.vault.storage()
        searchCacheBytes = try SearchCache(library).size()
    }
}

struct SearchCache {
    let root: URL
    private let manager = FileManager.default
    private let folders = ["search-v1", "extract-v1", "ocr-v1"]

    init(_ library: Library) {
        root = Device.cache.appendingPathComponent(library.id.uuidString, isDirectory: true)
    }

    private func locked<T>(exclusive: Bool, _ action: () throws -> T) throws -> T {
        let fd = open(root.path, O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw Problem.message("Cannot open the local search cache.") }
        defer { close(fd) }
        guard flock(fd, (exclusive ? LOCK_EX : LOCK_SH) | LOCK_NB) == 0 else {
            throw Problem.message("Search is using this cache. Retry when it finishes.")
        }
        for name in folders {
            let folder = root.appendingPathComponent(name)
            if (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true ||
                manager.fileExists(atPath: folder.appendingPathComponent("workspace.json").path) {
                throw Problem.message("Cannot manage an unexpected folder inside the local search cache.")
            }
        }
        return try action()
    }

    func withIndex<T>(_ action: (URL) throws -> T) throws -> T {
        try manager.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? trim(all: false) }
        return try locked(exclusive: false) { try action(root) }
    }

    static func build<T>(in folder: URL, action: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fd = open(folder.path, O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw Problem.message("Cannot open the search cache.") }
        defer { close(fd) }
        let start = Date()
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            try Task.checkCancellation()
            guard errno == EWOULDBLOCK, Date().timeIntervalSince(start) < 95 else {
                throw Problem.message("Another index build is still running.")
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return try action()
    }

    func size() throws -> Int64 {
        guard manager.fileExists(atPath: root.path) else { return 0 }
        return try locked(exclusive: false) {
            var bytes: Int64 = 0
            for name in folders {
                let folder = root.appendingPathComponent(name)
                guard let walker = manager.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]) else { continue }
                for case let url as URL in walker {
                    let props = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                    if props.isRegularFile == true { bytes += Int64(props.fileSize ?? 0) }
                }
            }
            return bytes
        }
    }

    func trim(all: Bool) throws {
        guard manager.fileExists(atPath: root.path) else { return }
        try locked(exclusive: true) {
            if all {
                for name in folders {
                    let path = root.appendingPathComponent(name)
                    if manager.fileExists(atPath: path.path) { try manager.removeItem(at: path) }
                }
            } else {
                let path = root.appendingPathComponent("search-v1")
                guard manager.fileExists(atPath: path.path) else { return }
                let entries = try manager.contentsOfDirectory(at: path, includingPropertiesForKeys: [.contentModificationDateKey])
                let ranked = try entries.compactMap { url -> (URL, Date)? in
                    let name = url.lastPathComponent
                    if name.hasPrefix(".invalid-") || name.hasPrefix(".building-") { return (url, .distantPast) }
                    guard name.count == 64, name.allSatisfy(\.isHexDigit) else { return nil }
                    return (url, try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? .distantPast)
                }.sorted { $0.1 > $1.1 }
                for (index, entry) in ranked.enumerated() where index >= 4 || entry.1 == .distantPast {
                    try manager.removeItem(at: entry.0)
                }
            }
        }
    }
}

extension Library {
    func backup(to url: URL, referencedOnly: Bool = false, activeOnly: Bool = false, goal: UUID? = nil) throws -> WorkspaceStorage {
        if !activeOnly && goal == nil { return try vault.copy(to: url, referencedOnly: referencedOnly) }
        return try vault.copy(to: url) { snapshot, inventory in
            let state = LibraryState(snapshot)
            guard state.pending.isEmpty, goal == nil || goal.flatMap({ state.current[$0]?.kind }) == .goal else {
                throw Problem.message("Wait for a readable workspace and choose an available goal.")
            }
            let members = state.all + state.conflicts.values.flatMap { $0 }
            var retained = Set(members.compactMap { entry -> UUID? in
                if activeOnly && entry.record.archived && state.conflicts[entry.id] == nil { return nil }
                if let goal {
                    let parents = entry.kind == .goal ? [entry.id] : entry.record.goals
                    if !parents.contains(where: { state.ancestry($0).contains(goal) }) { return nil }
                }
                return entry.id
            })
            let history = Dictionary(grouping: inventory, by: \.record)
            let pattern = try NSRegularExpression(pattern: "[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}")
            var traces = Set<String>()
            var queue = Array(retained)
            func includeLinks(_ bytes: Data) {
                let text = String(decoding: bytes, as: UTF8.self) as NSString
                for match in pattern.matches(in: text as String, range: NSRange(location: 0, length: text.length)) {
                    guard let key = UUID(uuidString: text.substring(with: match.range)),
                          history[key] != nil, retained.insert(key).inserted else { continue }
                    queue.append(key)
                }
            }
            while let id = queue.popLast() {
                for version in history[id] ?? [] {
                    try Task.checkCancellation()
                    let saved = try Saved(version)
                    try includeLinks(Codec.encode(saved.record))
                    if let chat = saved.record.content.conversation {
                        for turn in chat.turns {
                            if let digest = turn.request, traces.insert(digest).inserted {
                                try includeLinks(self.vault.data(digest))
                            }
                        }
                    }
                }
            }
            return retained
        }
    }
}
