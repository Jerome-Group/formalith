import CryptoKit
import Foundation

struct WorkspaceIdentity: Codable {
    let version: Int
    let id: UUID
}

struct RevisionHeader: Codable {
    let version: Int
    let workspace: UUID
    let record: UUID
    let parents: [String]
    let author: String
    let date: Date
    let assets: [String]
    let operation: UUID

    func revision(id: String, payload: Data) -> Revision {
        Revision(id: id, record: record, payload: payload, parents: parents, author: author,
                 date: date, assets: assets, operation: operation)
    }
}

final class VaultFiles {
    static let revisionLimit = 32 * 1024 * 1024
    private static let digestCharacters = Set("0123456789abcdef".utf8)
    private static let headerPrefix = Data("{\"metadata\":".utf8)
    private static let payloadPrefix = Data("\n\"payload\":\n".utf8)
    private static let trailer = Data("\n}\n".utf8)
    private static let chunkSize = 1024 * 1024

    private struct Stamp: Equatable {
        let device: dev_t
        let inode: ino_t
        let size: off_t
        let modified: Int
        let modifiedNanoseconds: Int
        let changed: Int
        let changedNanoseconds: Int

        init(_ info: stat) {
            device = info.st_dev
            inode = info.st_ino
            size = info.st_size
            modified = info.st_mtimespec.tv_sec
            modifiedNanoseconds = info.st_mtimespec.tv_nsec
            changed = info.st_ctimespec.tv_sec
            changedNanoseconds = info.st_ctimespec.tv_nsec
        }
    }

    private final class Cached<Value> {
        let stamp: Stamp
        let value: Value

        init(_ stamp: Stamp, _ value: Value) {
            self.stamp = stamp
            self.value = value
        }
    }

    let root: URL
    private let revisions = NSCache<NSString, Cached<Revision>>()
    private let objects = NSCache<NSString, Cached<Void>>()
    var workspace: URL { root.appendingPathComponent("workspace.json") }

    init(root: URL) {
        self.root = root
        revisions.totalCostLimit = 64 * 1024 * 1024
        objects.countLimit = 16_384
    }

    static func isDigest(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { digestCharacters.contains($0) }
    }

    static func digest(_ bytes: Data) -> String {
        hex(SHA256.hash(data: bytes))
    }

    static func hex(_ hash: SHA256.Digest) -> String {
        hash.map { String(format: "%02x", $0) }.joined()
    }

    func locked<T>(_ body: () throws -> T) throws -> T {
        // The local root inode is stable across path aliases and needs no synchronized lock file.
        let fd = try openDirectory(root)
        defer { close(fd) }
        while flock(fd, LOCK_EX) != 0 {
            let code = errno
            if code != EINTR { throw VaultError.io(path: root.path, code: code) }
        }
        return try body()
    }

    func identity() throws -> UUID {
        guard let bytes = try read(workspace, limit: 4096) else {
            throw VaultError.invalidWorkspace("workspace.json is missing.")
        }
        guard let identity = try? JSONDecoder().decode(WorkspaceIdentity.self, from: bytes) else {
            throw VaultError.invalidWorkspace("workspace.json is unreadable.")
        }
        guard identity.version == 1 else {
            throw VaultError.invalidWorkspace("Format version \(identity.version) is unsupported.")
        }
        return identity.id
    }

    func revision(_ record: UUID, _ digest: String, create: Bool = false) throws -> URL {
        guard Self.isDigest(digest) else { throw VaultError.invalidDigest(digest) }
        return try directory(["records", record.uuidString.lowercased()], create: create)
            .appendingPathComponent(digest + ".json")
    }

    func object(_ digest: String, create: Bool = false) throws -> URL {
        guard Self.isDigest(digest) else { throw VaultError.invalidDigest(digest) }
        return try directory(["objects", String(digest.prefix(2))], create: create)
            .appendingPathComponent(digest)
    }

    // Write before admitting a competing revision. Reopening a folder must not bypass its owner's decision.
    func deferResolution(of revision: Revision) throws {
        let marker = try directory([".formalith-review"], create: true).appendingPathComponent(revision.id)
        try publish(Data(), to: marker)
    }

    func awaitsResolution(_ revision: Revision) throws -> Bool {
        try info(directory([".formalith-review"]).appendingPathComponent(revision.id)) != nil
    }

    private func metadata(_ url: URL) throws -> stat? {
        var result = stat()
        guard lstat(url.path, &result) == 0 else {
            let code = errno
            if code == ENOENT { return nil }
            throw VaultError.io(path: url.path, code: code)
        }
        return result
    }

    func info(_ url: URL) throws -> stat? {
        guard let result = try metadata(url) else { return nil }
        guard result.st_mode & S_IFMT == S_IFREG else { throw VaultError.invalidPath(url.path) }
        return result
    }

    private func directory(_ components: [String], create: Bool = false) throws -> URL {
        var current = root
        for component in components {
            let child = current.appendingPathComponent(component, isDirectory: true)
            if create, try metadata(child) == nil {
                if mkdir(child.path, 0o700) != 0 {
                    let code = errno
                    guard code == EEXIST else { throw VaultError.io(path: child.path, code: code) }
                }
                try syncDirectory(current)
            }
            if let state = try metadata(child), state.st_mode & S_IFMT != S_IFDIR {
                throw VaultError.invalidPath(child.path)
            }
            current = child
        }
        return current
    }

    private func openDirectory(_ url: URL) throws -> Int32 {
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw VaultError.io(path: url.path, code: errno) }
        return fd
    }

    private func syncDirectory(_ url: URL) throws {
        let fd = try openDirectory(url)
        defer { close(fd) }
        while fsync(fd) != 0 {
            let code = errno
            if code != EINTR { throw VaultError.io(path: url.path, code: code) }
        }
    }

    private func entries(_ url: URL) throws -> [String] {
        guard let state = try metadata(url) else { return [] }
        guard state.st_mode & S_IFMT == S_IFDIR else { throw VaultError.invalidPath(url.path) }
        return try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
    }

    func openFile(_ url: URL) throws -> FileHandle? {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        if fd < 0 {
            let code = errno
            if code == ENOENT { return nil }
            throw VaultError.io(path: url.path, code: code)
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard try stamp(handle, at: url).size >= 0 else { throw VaultError.invalidPath(url.path) }
        return handle
    }

    private func stamp(_ handle: FileHandle, at url: URL) throws -> Stamp {
        var state = stat()
        guard fstat(handle.fileDescriptor, &state) == 0 else {
            throw VaultError.io(path: url.path, code: errno)
        }
        guard state.st_mode & S_IFMT == S_IFREG else { throw VaultError.invalidPath(url.path) }
        return Stamp(state)
    }

    func read(_ url: URL, limit: Int? = nil) throws -> Data? {
        guard let handle = try openFile(url) else { return nil }
        let start = try stamp(handle, at: url)
        if let limit, start.size > limit { throw VaultError.corruptFile(url.path) }

        var bytes = Data()
        while let chunk = try handle.read(upToCount: Self.chunkSize), !chunk.isEmpty {
            bytes.append(chunk)
            if let limit, bytes.count > limit { throw VaultError.corruptFile(url.path) }
        }
        guard try stamp(handle, at: url) == start, bytes.count == start.size,
              try info(url).map(Stamp.init) == start else {
            throw VaultError.corruptFile(url.path)
        }
        return bytes
    }

    func publish(_ bytes: Data, to url: URL, asset: Bool = false) throws {
        try publish(to: url) { try $0.write(contentsOf: bytes) }
        if !asset, try read(url, limit: Self.revisionLimit) != bytes {
            throw VaultError.corruptFile(url.path)
        }
    }

    private func publish(to url: URL, write: (FileHandle) throws -> Void) throws {
        if try info(url) != nil { return }
        let parent = url.deletingLastPathComponent()
        let staged = parent.appendingPathComponent(".formalith-stage-\(UUID().uuidString)")
        let fd = open(staged.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw VaultError.io(path: staged.path, code: errno) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { _ = unlink(staged.path) }
        try write(handle)
        try handle.synchronize()
        try handle.close()
        if renamex_np(staged.path, url.path, UInt32(RENAME_EXCL)) != 0 {
            let code = errno
            guard code == EEXIST else { throw VaultError.io(path: url.path, code: code) }
        }
        try syncDirectory(parent)
    }

    private func hash(_ url: URL, copyingTo output: FileHandle? = nil) throws -> (String, Stamp) {
        guard let input = try openFile(url) else { throw VaultError.missingAsset(url.lastPathComponent) }
        let start = try stamp(input, at: url)
        var hasher = SHA256()
        var length = 0
        while let chunk = try input.read(upToCount: Self.chunkSize), !chunk.isEmpty {
            hasher.update(data: chunk)
            try output?.write(contentsOf: chunk)
            length += chunk.count
        }
        guard try stamp(input, at: url) == start, length == start.size,
              try info(url).map(Stamp.init) == start else {
            throw VaultError.corruptFile(url.path)
        }
        return (Self.hex(hasher.finalize()), start)
    }

    func copyAsset(from source: URL, digest: String, to destination: URL) throws {
        try publish(to: destination) { output in
            let (actual, _) = try hash(source, copyingTo: output)
            guard actual == digest else { throw VaultError.corruptFile(source.path) }
        }
        try validateAsset(digest)
    }

    func restore(_ bytes: Data, for record: UUID, at version: String, asset: String, workspace: UUID) throws -> URL? {
        let file = try revision(record, version)
        let checked = try loadRevision(file, id: version, record: record, workspace: workspace, verify: true)
        guard checked.assets.contains(asset) else { throw VaultError.invalidDigest(asset) }
        let url = try object(asset, create: true)
        var recovered: URL?
        if try info(url) != nil {
            let (actual, stamp) = try hash(url)
            if actual == asset { return nil }
            let folder = try directory(["Recovered"], create: true)
            let copy = folder.appendingPathComponent("\(asset)-\(UUID().uuidString).damaged")
            guard try info(url).map(Stamp.init) == stamp else { throw VaultError.corruptFile(url.path) }
            guard renamex_np(url.path, copy.path, UInt32(RENAME_EXCL)) == 0 else {
                throw VaultError.io(path: url.path, code: errno)
            }
            try syncDirectory(folder)
            recovered = copy
        }
        try publish(bytes, to: url, asset: true)
        try validateAsset(asset, verify: true)
        return recovered
    }

    func validateAsset(_ digest: String, verify: Bool = false) throws {
        let path = try object(digest)
        guard let info = try info(path) else { throw VaultError.missingAsset(digest) }
        let key = digest as NSString
        if !verify, objects.object(forKey: key)?.stamp == Stamp(info) { return }
        let (actual, stamp) = try hash(path)
        guard digest == actual else { throw VaultError.corruptFile(path.path) }
        objects.setObject(Cached(stamp, ()), forKey: key)
    }

    func publishRevision(
        workspace: UUID, record: UUID, parents: [String], payload: Data,
        assets: [String], author: String, operation: UUID, date: Date
    ) throws -> Revision {
        let header = RevisionHeader(version: 1, workspace: workspace, record: record, parents: parents,
                                    author: author, date: date, assets: assets, operation: operation)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var bytes = Self.headerPrefix
        bytes.append(try encoder.encode(header))
        bytes.append(0x2c)
        bytes.append(Self.payloadPrefix)
        bytes.append(payload)
        bytes.append(Self.trailer)
        guard bytes.count <= Self.revisionLimit else { throw VaultError.revisionTooLarge }
        let digest = Self.digest(bytes)
        let url = try revision(record, digest, create: true)
        try publish(bytes, to: url)
        return header.revision(id: digest, payload: payload)
    }

    private func loadRevision(_ url: URL, id: String, record: UUID, workspace: UUID, verify: Bool) throws -> Revision {
        guard let state = try info(url) else { throw VaultError.corruptFile(url.path) }
        let key = url.path as NSString
        if !verify, let entry = revisions.object(forKey: key), entry.stamp == Stamp(state) {
            return entry.value
        }
        guard let bytes = try read(url, limit: Self.revisionLimit), Self.digest(bytes) == id,
              bytes.starts(with: Self.headerPrefix), bytes.suffix(Self.trailer.count) == Self.trailer,
              let separator = bytes.firstIndex(of: 0x0a),
              separator > Self.headerPrefix.count, bytes[separator - 1] == 0x2c,
              bytes[separator...].starts(with: Self.payloadPrefix) else {
            throw VaultError.corruptFile(url.path)
        }
        let headerBytes = bytes[Self.headerPrefix.count..<(separator - 1)]
        let start = separator + Self.payloadPrefix.count
        let end = bytes.count - Self.trailer.count
        guard start < end,
              let header = try? JSONDecoder().decode(RevisionHeader.self, from: headerBytes),
              header.version == 1, header.workspace == workspace, header.record == record,
              header.date.timeIntervalSinceReferenceDate.isFinite,
              header.parents == Array(Set(header.parents)).sorted(), !header.parents.contains(id),
              header.assets == Array(Set(header.assets)).sorted(),
              (header.parents + header.assets).allSatisfy(Self.isDigest) else {
            throw VaultError.corruptFile(url.path)
        }
        let payload = Data(bytes[start..<end])
        guard (try? JSONValue(payload)) != nil else { throw VaultError.corruptFile(url.path) }
        let revision = header.revision(id: id, payload: payload)
        revisions.setObject(Cached(Stamp(state), revision), forKey: key, cost: bytes.count)
        return revision
    }

    private func verifiedCopy(_ name: String, in folder: URL, suffix: String = "") -> Bool {
        let id = String(name.prefix(64))
        guard Self.isDigest(id),
              name.dropFirst(64).range(of: #"^( \([1-9][0-9]*\))+\z"#, options: .regularExpression) != nil else { return false }
        let copy = folder.appendingPathComponent(name + suffix)
        let original = folder.appendingPathComponent(id + suffix)
        return (try? hash(original).0) == id && (try? hash(copy).0) == id
    }

    func inventory(workspace: UUID, verify: Bool = false) throws -> (records: [UUID: [Revision]], issues: [UUID: [String]]) {
        let records = try directory(["records"])
        var found: [UUID: [Revision]] = [:]
        var issues: [UUID: [String]] = [:]
        for name in try entries(records) {
            guard let record = UUID(uuidString: name), name == record.uuidString.lowercased() else { continue }
            let folder = records.appendingPathComponent(name, isDirectory: true)
            do {
                let files = try entries(folder).filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }
                if files.isEmpty {
                    issues[record] = ["Waiting for the first revision of \(name)."]
                }
                for file in files {
                    let url = folder.appendingPathComponent(file)
                    let id = String(file.dropLast(5))
                    do {
                        if !Self.isDigest(id) {
                            if verifiedCopy(id, in: folder, suffix: ".json") { continue }
                            throw VaultError.invalidPath(url.path)
                        }
                        try found[record, default: []].append(
                            loadRevision(url, id: id, record: record, workspace: workspace, verify: verify)
                        )
                    } catch {
                        issues[record, default: []].append(error.localizedDescription)
                    }
                }
            } catch {
                issues[record, default: []].append(error.localizedDescription)
            }
        }
        return (found, issues)
    }

    func scan(workspace: UUID, verify: Bool = false) throws -> RevisionGraph {
        let inventory = try inventory(workspace: workspace, verify: verify)
        let digests = Set(inventory.records.values.flatMap { $0.flatMap(\.assets) })
        var unavailable: [String: String] = [:]
        for digest in digests.sorted() {
            do { try validateAsset(digest) }
            catch { unavailable[digest] = error.localizedDescription }
        }
        return RevisionGraph(found: inventory.records, fileIssues: inventory.issues, unavailable: unavailable)
    }

    func objectInventory() throws -> (digests: [String], issues: [String]) {
        let folder = try directory(["objects"])
        var digests: [String] = []
        var issues: [String] = []
        for prefix in try entries(folder) where prefix.utf8.count == 2 && prefix.utf8.allSatisfy(Self.digestCharacters.contains) {
            do {
                let bucket = folder.appendingPathComponent(prefix, isDirectory: true)
                for name in try entries(bucket) where !name.hasPrefix(".") {
                    if Self.isDigest(name), name.hasPrefix(prefix) {
                        digests.append(name)
                    } else if !name.hasPrefix(prefix) || !verifiedCopy(name, in: bucket) {
                        let path = bucket.appendingPathComponent(name)
                        issues.append(VaultError.invalidPath(path.path).localizedDescription)
                    }
                }
            } catch {
                issues.append(error.localizedDescription)
            }
        }
        return (digests, issues)
    }

    func auditObjects() throws -> [String] {
        let inventory = try objectInventory()
        var issues = inventory.issues
        for digest in inventory.digests {
            do { try validateAsset(digest, verify: true) }
            catch { issues.append(error.localizedDescription) }
        }
        return issues
    }
}
