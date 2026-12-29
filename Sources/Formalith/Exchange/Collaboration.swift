import Engines
import Foundation

struct Collaboration: Sendable {
    let library: Library
    let remote: ManuscriptGit
    let version: ManuscriptGit.Version
    let entries: [String: FileValue]
    let baseline: Project.Baseline
    let local: Saved?
    var incoming: ProjectReturn?

    var connected: Bool { local?.record.content.project?.remote == baseline }
    var outgoing: [String] {
        guard let current = local?.record.content.project?.files else { return [] }
        return Set(current.keys).union(entries.keys).filter { current[$0] != entries[$0] }.sorted()
    }
    var roots: [String] {
        entries.keys.filter { Transfer.language(($0 as NSString).pathExtension) == .manuscript && entries[$0]?.text != nil }
            .sorted { ($0 != "main.tex" && $1 == "main.tex") ? false : ($0 == "main.tex" && $1 != "main.tex") || $0 < $1 }
    }

    static func compare(_ remote: ManuscriptGit, in library: Library, project: Saved?) async throws -> Self {
        let version = try await remote.read()
        return try Self(library: library, remote: remote, version: version, local: project)
    }

    init(library: Library, remote: ManuscriptGit, version: ManuscriptGit.Version, local: Saved?) throws {
        self.library = library
        self.remote = remote
        self.version = version
        self.local = local
        var incomingFiles: [String: FileValue] = [:]
        for (name, data) in version.files {
            try Project.checkPath(name)
            if let text = Library.decodeText(data, name: name) { incomingFiles[name] = .text(text) }
            else { incomingFiles[name] = .asset(data.digest) }
        }
        entries = incomingFiles
        baseline = Project.Baseline(destination: remote.identity.utf8Data.digest, branch: version.branch,
                                    commit: version.commit, files: version.files.mapValues(\.digest))
        if let local {
            guard local.kind == .manuscript, var project = local.record.content.project else {
                throw Problem.message("Choose a manuscript.")
            }
            var prior = local
            project.files = [:]
            if let base = project.remote, base.destination == baseline.destination, base.branch == version.branch {
                for (name, digest) in base.files {
                    try Project.checkPath(name)
                    if baseline.files[name] == digest { project.files[name] = incomingFiles[name] }
                    else {
                        let bytes = try library.vault.data(digest)
                        project.files[name] = Library.decodeText(bytes, name: name).map(FileValue.text) ?? .asset(digest)
                    }
                }
                prior.revision = base.commit
            }
            prior.record.content = .project(project)
            incoming = try ProjectReturn(original: local, base: prior, incoming: incomingFiles)
        }
    }

    func apply(title: String = "", goal: UUID? = nil, root: String? = nil, operation: UUID = UUID()) async throws -> Saved {
        var record: Record
        if let plan = incoming {
            record = try plan.combined()
        } else {
            guard let entry = root ?? roots.first, roots.contains(entry) else { throw Problem.message("Select a TeX entry file.") }
            let project = try Transfer(library: library).project(files: entries, root: entry)
            record = Record(id: operation, title: title.nonempty ?? "Manuscript " + remote.projectID, content: .project(project),
                            goals: goal.map { [$0] } ?? [])
        }
        guard case .project(var project) = record.content else { throw Problem.message("Choose a manuscript.") }
        for bytes in version.files.values {
            try Task.checkCancellation()
            try library.vault.put(bytes)
        }
        project.remote = baseline
        record.content = .project(project)
        return try library.save(record, base: local?.revision, author: "Coauthor exchange", operation: operation)
    }

    func publish(paths: Set<String>, operation: UUID = UUID()) async throws -> Saved {
        guard connected, !paths.isEmpty, paths.isSubset(of: Set(outgoing)), let local,
              let project = local.record.content.project, try library.get(local.id).revision == local.revision else {
            throw Problem.message("Compare the current local and remote versions before publishing.")
        }
        let files = try library.files(project)
        let content = files.filter { paths.contains($0.key) }
        let removing = paths.subtracting(content.keys)
        let published = try await remote.publish(content, removing: removing, against: version)
        do {
            var record = local.record
            var updated = project
            let digests = try published.files.mapValues { try library.vault.put($0) }
            updated.remote = Project.Baseline(destination: baseline.destination, branch: published.branch,
                                              commit: published.commit, files: digests)
            record.content = .project(updated)
            return try library.save(record, base: local.revision, author: "Published manuscript", operation: operation)
        } catch {
            throw Problem.message("Published \(published.commit.shortDigest). Local work was retained. Compare again to update the shared version.")
        }
    }
}
