import Foundation

public struct ManuscriptGit: Sendable {
    public struct Version: Sendable {
        public let commit: String
        public let branch: String
        public let files: [String: Data]
    }

    private let address: String
    private let local: Bool
    public let projectID: String
    public var identity: String { local ? address : "git.overleaf.com/" + projectID }

    public init(overleaf: String) throws {
        let input = overleaf.trimmingCharacters(in: .whitespacesAndNewlines)
        let bad = EngineError.invalidInput("Enter the project ID or a Git URL copied from Overleaf, without a token.")
        let id: String
        if input.contains("/") {
            guard let url = URLComponents(string: input), url.scheme == "https", url.host == "git.overleaf.com",
                  url.user == nil || url.user == "git", url.password == nil, url.port == nil,
                  url.query == nil, url.fragment == nil, url.path.hasPrefix("/") else { throw bad }
            id = String(url.path.dropFirst())
        } else { id = input }
        guard (5...128).contains(id.utf8.count), id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { throw bad }
        projectID = id
        address = "https://git@git.overleaf.com/" + id
        local = false
    }

    public init(repository: URL) throws {
        guard repository.isFileURL, (try repository.resourceValues(forKeys: [.isDirectoryKey])).isDirectory == true else {
            throw EngineError.invalidInput("Select a local Git repository.")
        }
        let root = repository.resolvingSymlinksInPath().standardizedFileURL
        address = root.absoluteString
        projectID = root.lastPathComponent
        local = true
    }

    public func read() async throws -> Version {
        let job = try Checkout(address: address, local: local)
        defer { job.scratch.remove() }
        try await job.fetch()
        return try await job.snapshot()
    }

    public func publish(_ updates: [String: Data], removing: Set<String>, against version: Version) async throws -> Version {
        guard Set(updates.keys).isDisjoint(with: removing), removing.isSubset(of: Set(version.files.keys)),
              !updates.isEmpty || !removing.isEmpty else { throw EngineError.invalidInput("Choose files to publish.") }
        for name in updates.keys { try Checkout.validate(name) }
        let job = try Checkout(address: address, local: local)
        defer { job.scratch.remove() }
        try await job.fetch()
        guard job.head == version.commit, job.branch == version.branch else {
            throw EngineError.invalidInput("The remote project changed. Compare it again before publishing.")
        }
        var expected = version.files
        for name in removing { expected.removeValue(forKey: name) }
        expected.merge(updates) { _, new in new }
        guard expected != version.files, expected.count <= 3000, Set(expected.keys.map { $0.lowercased() }).count == expected.count,
              expected.values.allSatisfy({ $0.count <= Checkout.maximumBlob }),
              expected.values.reduce(0, { $0 + $1.count }) <= 300_000_000 else {
            throw EngineError.invalidInput("Select changed files with distinct names, up to 48 MB per file and 300 MB per project.")
        }
        try await job.commit(updates, removing: removing)
        let staged = try await job.snapshot()
        guard staged.files == expected else { throw EngineError.launch("The Git tree differs from the reviewed files.") }
        try await job.push()
        do {
            let received = try await read()
            guard received.files == expected else {
                throw EngineError.launch("The published files changed before confirmation.")
            }
            return received
        } catch {
            throw EngineError.launch("The push returned success but could not be confirmed. Compare the remote project before retrying.")
        }
    }
}

private final class GitInput: ToolExchange, @unchecked Sendable {
    var data: Data
    init(_ data: Data) { self.data = data }
    func receive(_ bytes: Data) {}
    func takeInput() -> Data { defer { data = Data() }; return data }
    var inputClosed: Bool { true }
}

private final class Checkout {
    let scratch: Scratch
    let address: String
    let local: Bool
    var head = ""
    var branch = ""
    private let deadline = ContinuousClock.now.advanced(by: .seconds(150))
    static let maximumBlob = 48_000_000

    init(address: String, local: Bool) throws {
        self.scratch = try Scratch()
        self.address = address
        self.local = local
    }

    static func validate(_ name: String) throws {
        try Scratch.validate(name)
        guard !name.contains("\\"), !name.contains(":"), name.utf8.count < 1024,
              !name.split(separator: "/").contains(where: { $0.hasPrefix(".") }) else {
            throw EngineError.invalidInput("Use regular project files with relative names.")
        }
    }

    @discardableResult
    func git(_ args: [String], input: Data? = nil, limit: Int = 2_000_000) async throws -> Data {
        try Task.checkCancellation()
        let seconds = ContinuousClock.now.duration(to: deadline).components.seconds
        guard seconds > 0 else { throw EngineError.launch("Git exchange timed out.") }
        let env = [
            "HOME": NSHomeDirectory(), "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C",
            "GIT_TERMINAL_PROMPT": "0", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_ALLOW_PROTOCOL": local ? "file" : "https", "GIT_OPTIONAL_LOCKS": "0",
            "GIT_AUTHOR_NAME": "Formalith", "GIT_AUTHOR_EMAIL": "formalith@localhost",
            "GIT_COMMITTER_NAME": "Formalith", "GIT_COMMITTER_EMAIL": "formalith@localhost"
        ]
        let common = ["-c", "credential.helper=osxkeychain", "-c", "core.hooksPath=/dev/null", "-c", "http.followRedirects=false"]
        let command = ToolCommand(executable: URL(fileURLWithPath: "/usr/bin/git"), arguments: common + args,
                                  directory: scratch.root, environment: env,
                                  limits: RunLimits(timeout: Double(seconds), maximumOutputBytes: limit))
        let run = try await runTool(command, exchange: input.map(GitInput.init))
        try Task.checkCancellation()
        guard run.succeeded else {
            let reason = run.standardError
            if !local && ["authentication", "password", "credential", "403", "401", "repository not found"].contains(where: { reason.localizedCaseInsensitiveContains($0) }) {
                throw EngineError.unavailable("Check project access and the Overleaf Git token stored by git-credential-osxkeychain for git@git.overleaf.com.")
            }
            let label = args.first ?? ""
            let detail = local ? String(reason.prefix(350)) : "Confirm connectivity and compare the remote version again."
            throw EngineError.launch("Git \(label) failed (\(run.outcome)). " + detail)
        }
        return run.stdout
    }

    private func string(_ args: [String]) async throws -> String {
        String(decoding: try await git(args), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func fetch() async throws {
        try await git(["init", "--quiet", "--bare"])
        let heads = try await string(["ls-remote", "--symref", address, "HEAD", "refs/heads/main", "refs/heads/master"])
        let names = ["refs/heads/main", "refs/heads/master"]
        guard let name = names.first(where: { heads.contains("ref: " + $0 + "\tHEAD") })
                ?? names.first(where: { heads.contains("\t" + $0) }) else {
            throw EngineError.invalidInput("Choose a repository with an existing main or master branch.")
        }
        branch = name
        try await git(["fetch", "--quiet", "--no-tags", "--no-recurse-submodules", address, name])
        head = try await string(["rev-parse", "--verify", "FETCH_HEAD^{commit}"])
    }

    private struct Entry {
        let name: String
        let oid: String
        let size: Int
    }

    func snapshot() async throws -> ManuscriptGit.Version {
        let tree = try await git(["ls-tree", "-rlz", head], limit: 5_000_000)
        var result = [String: Data]()
        var batch: [Entry] = []
        var total = 0, size = 0
        var names = Set<String>()
        for line in tree.split(separator: 0) {
            guard let string = String(data: line, encoding: .utf8), let tab = string.firstIndex(of: "\t") else {
                throw EngineError.invalidInput("The repository includes an unsupported filename.")
            }
            let name = String(string[string.index(after: tab)...])
            let fields = string[..<tab].split(separator: " ")
            guard fields.count == 4, ["100644", "100755"].contains(fields[0]), fields[1] == "blob", let bytes = Int(fields[3]) else {
                throw EngineError.invalidInput("Use regular files only. Symlinks and submodules cannot be exchanged.")
            }
            if name.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { continue }
            try Self.validate(name)
            total += bytes
            guard names.insert(name.lowercased()).inserted, names.count <= 3000, total <= 300_000_000, bytes <= Self.maximumBlob else {
                throw EngineError.invalidInput("Git exchange needs distinct names, up to 3,000 files, 48 MB per file and 300 MB in total.")
            }
            if size + bytes > Self.maximumBlob {
                result.merge(try await read(batch)) { _, value in value }
                batch = []
                size = 0
            }
            batch.append(Entry(name: name, oid: String(fields[2]), size: bytes))
            size += bytes
        }
        result.merge(try await read(batch)) { _, value in value }
        return ManuscriptGit.Version(commit: head, branch: branch, files: result)
    }

    private func read(_ entries: [Entry]) async throws -> [String: Data] {
        guard !entries.isEmpty else { return [:] }
        let ids = entries.map { $0.oid + "\n" }.joined()
        let bytes = try await git(["cat-file", "--batch"], input: Data(ids.utf8), limit: Self.maximumBlob + 1_000_000)
        var position = 0
        var result: [String: Data] = [:]
        for entry in entries {
            let header = Data("\(entry.oid) blob \(entry.size)\n".utf8)
            let begin = position + header.count, end = begin + entry.size
            guard end < bytes.count, bytes[position..<begin].elementsEqual(header), bytes[end] == 10 else {
                throw EngineError.launch("Incomplete Git file for \(entry.name).")
            }
            result[entry.name] = bytes.subdata(in: begin..<end)
            position = end + 1
        }
        return result
    }

    func commit(_ updates: [String: Data], removing: Set<String>) async throws {
        try await git(["read-tree", head])
        let files = updates.keys.sorted()
        var changes = Data()
        if !files.isEmpty {
            var names = Data()
            for (i, name) in files.enumerated() {
                let temporary = "part-\(i)"
                try updates[name]?.write(to: scratch.file(temporary), options: .withoutOverwriting)
                names.append(Data("\(temporary)\n".utf8))
            }
            let ids = try await git(["hash-object", "-w", "--no-filters", "--stdin-paths"], input: names)
            let hashes = String(decoding: ids, as: UTF8.self).split(separator: "\n")
            guard hashes.count == files.count else { throw EngineError.launch("Incomplete object list.") }
            for (name, hash) in zip(files, hashes) { changes.append(Data("100644 \(hash)\t\(name)\0".utf8)) }
        }
        for name in removing { changes.append(Data("0 \(String(repeating: "0", count: head.count))\t\(name)\0".utf8)) }
        try await git(["update-index", "-z", "--index-info"], input: changes)
        let tree = try await string(["write-tree"])
        head = try await string(["commit-tree", tree, "-p", head, "-m", "Update manuscript from Formalith"])
    }

    func push() async throws {
        try await git(["push", "--quiet", address, head + ":" + branch])
    }
}
