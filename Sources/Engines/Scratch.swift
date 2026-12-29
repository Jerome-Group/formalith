import Foundation
#if os(macOS)
import Darwin
#endif

struct Scratch {
    let root: URL

    init(files: [String: Data] = [:], parent: URL = FileManager.default.temporaryDirectory) throws {
        root = parent.appendingPathComponent("formalith-\(UUID().uuidString)", isDirectory: true)
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            for (path, bytes) in files {
                let target = try file(path)
                try manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try bytes.write(to: target, options: [.withoutOverwriting])
            }
        } catch {
            remove()
            throw error
        }
    }

    func file(_ path: String) throws -> URL {
        try Self.validate(path)
        return root.appendingPathComponent(path, isDirectory: false)
    }

    static func canonical(_ url: URL) -> URL {
        #if os(macOS)
        if let resolved = realpath(url.path, nil) {
            defer { free(resolved) }
            return URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
        }
        #endif
        return url
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }

    static func validate(_ path: String) throws {
        let invalid = path.split(separator: "/", omittingEmptySubsequences: false).contains {
            $0.isEmpty || $0 == "." || $0 == ".."
        }
        guard !path.isEmpty, !invalid, !path.utf8.contains(where: { $0 < 32 || $0 == 127 }) else {
            throw EngineError.invalidInput("Expected a relative project path, received \(path.debugDescription).")
        }
    }
}

func readArtifact(_ url: URL, within root: URL, limit: Int) throws -> Data? {
    let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.path
    let path = url.resolvingSymlinksInPath().standardizedFileURL.path
    guard path.hasPrefix(rootPath + "/") else {
        throw EngineError.invalidInput("Artifact points outside the job: \(url.lastPathComponent).")
    }
    guard FileManager.default.fileExists(atPath: path) else { return nil }
    let metadata = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
    guard metadata.isRegularFile == true, metadata.isSymbolicLink != true else {
        throw EngineError.invalidInput("Artifact is not a regular file: \(url.lastPathComponent).")
    }
    guard let size = metadata.fileSize, size <= limit else {
        throw EngineError.invalidInput("Artifact exceeds the \(limit)-byte limit: \(url.lastPathComponent).")
    }
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    let bytes = try handle.read(upToCount: limit + 1) ?? Data()
    guard bytes.count <= limit else {
        throw EngineError.invalidInput("Artifact exceeds the \(limit)-byte limit: \(url.lastPathComponent).")
    }
    return bytes
}
