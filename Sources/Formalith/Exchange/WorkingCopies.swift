import Foundation

struct WorkingCopy: Codable, Identifiable, Sendable {
    let id: UUID
    let workspace: UUID
    let record: UUID
    let revision: String
    let created: Date

    private static func root(_ workspace: UUID, _ record: UUID) -> URL {
        Device.support.appendingPathComponent("Working copies/\(workspace)/\(record)", isDirectory: true)
    }
    private var location: URL { Self.root(workspace, record).appendingPathComponent(id.uuidString, isDirectory: true) }
    var folder: URL { location.appendingPathComponent("Files", isDirectory: true) }
    private var reviewed: URL { location.appendingPathComponent("Reviewed.json") }

    static func create(_ item: Saved, in library: Library, operation: UUID = UUID()) throws -> Self {
        guard item.record.content.project != nil, !item.record.archived else { throw Problem.message("Choose an active project.") }
        let copy = Self(id: operation, workspace: library.id, record: item.id, revision: item.revision, created: Date())
        let manager = FileManager.default
        if manager.fileExists(atPath: copy.location.path) {
            let current = try open(operation, project: item.id, in: library)
            guard current.revision == item.revision else { throw Problem.message("This copy starts at a different revision.") }
            return current
        }
        let root = copy.location.deletingLastPathComponent()
        let stage = root.appendingPathComponent(".prepare-\(UUID())", isDirectory: true)
        try manager.createDirectory(at: stage, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: stage) }
        _ = try Transfer(library: library).export(item, to: stage.appendingPathComponent("Files", isDirectory: true))
        try Codec.encode(copy, pretty: true).write(to: stage.appendingPathComponent("Origin.json"), options: .withoutOverwriting)
        try manager.moveItem(at: stage, to: copy.location)
        return copy
    }

    static func open(_ id: UUID, project: UUID, in library: Library) throws -> Self {
        let dir = root(library.id, project).appendingPathComponent(id.uuidString)
        let source = dir.appendingPathComponent("Origin.json")
        guard try dir.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
              try source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw Problem.message("Choose an original working copy on this Mac.")
        }
        let value = try Codec.decode(Self.self, Data(contentsOf: source))
        guard value.workspace == library.id, value.record == project, value.id == id else {
            throw Problem.message("This copy belongs to another project or workspace.")
        }
        return value
    }

    static func list(_ item: Saved, in library: Library) throws -> [Self] {
        let dir = root(library.id, item.id)
        guard FileManager.default.fileExists(atPath: dir.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(atPath: dir.path).compactMap(UUID.init(uuidString:))
            .map { try open($0, project: item.id, in: library) }.sorted { $0.created > $1.created }
    }

    struct Baseline: Codable {
        let receipt: String
        let files: [String: FileValue]
    }

    func baseline(in library: Library) throws -> Saved {
        guard workspace == library.id else { throw Problem.message("Open the original workspace.") }
        var previous = try library.dereference(Reference(record: record, revision: revision))
        if FileManager.default.fileExists(atPath: reviewed.path) {
            let baseline = try Codec.decode(Baseline.self, Data(contentsOf: reviewed))
            guard var project = previous.record.content.project else { throw Problem.message("Missing project.") }
            _ = try library.dereference(Reference(record: record, revision: baseline.receipt))
            project.files = baseline.files
            previous.record.content = .project(project)
            previous.revision = baseline.receipt
        }
        return previous
    }

    func acknowledge(_ files: [String: FileValue], receipt: String) throws {
        try Codec.encode(Baseline(receipt: receipt, files: files)).write(to: reviewed, options: .atomic)
    }
}

struct ExternalComparison: Sendable {
    let url: URL
    let copy: WorkingCopy?
    let snapshot: String
    let incoming: [String: FileValue]
    var plan: ProjectReturn

    init(in library: Library, project: Saved, copy: WorkingCopy) throws {
        try self.init(in: library, project: project, base: copy.baseline(in: library), url: copy.folder, copy: copy)
    }

    init(in library: Library, project: Saved, base: Saved, url: URL, copy: WorkingCopy? = nil) throws {
        self.url = url
        self.copy = copy
        let earlier = base.record.content.project?.files ?? [:]
        let bytes = try Transfer(library: library).readBytes(url)
        let values = Self.decode(bytes, earlier: earlier, managed: copy != nil)
        incoming = values
        plan = try ProjectReturn(original: project, base: base, incoming: values)
        snapshot = try Self.fingerprint(project, base, copy, values)
    }

    private static func decode(_ bytes: [String: Data], earlier: [String: FileValue], managed: Bool) -> [String: FileValue] {
        var files: [String: FileValue] = [:]
        for (path, data) in bytes {
            if managed && earlier[path] == nil {
                let name = path as NSString
                let ext = name.pathExtension.lowercased()
                if ["aux", "fdb_latexmk", "fls", "blg", "olean", "ilean", "pyc"].contains(ext)
                    || path.hasSuffix(".synctex.gz") || path.contains("__pycache__/") { continue }
                if ["pdf", "log", "out", "toc"].contains(ext), earlier[name.deletingPathExtension + ".tex"] != nil { continue }
            }
            let text = earlier[path]?.text == nil ? Library.decodeText(data, name: path) : String(data: data, encoding: .utf8)
            files[path] = text.map(FileValue.text) ?? .asset(data.digest)
        }
        return files
    }

    private static func fingerprint(_ project: Saved, _ base: Saved, _ copy: WorkingCopy?,
                                    _ incoming: [String: FileValue]) throws -> String {
        let files = try Codec.encode(incoming).digest
        let prior = try Codec.encode(base.record.content.project?.files).digest
        return [project.id.uuidString, project.revision, base.revision, prior, copy?.id.uuidString ?? "", files]
            .joined(separator: "\n").utf8Data.digest
    }

    func apply(in library: Library, operation: UUID = UUID()) throws -> Saved {
        let record = try plan.combined()
        guard !plan.changes.isEmpty, let project = record.content.project else { throw Problem.message("No changes to apply.") }
        let current = try library.get(plan.original.id)
        let previous = try copy?.baseline(in: library) ?? plan.base
        let bytes = try Transfer(library: library).readBytes(url)
        let fresh = Self.decode(bytes, earlier: previous.record.content.project?.files ?? [:], managed: copy != nil)
        guard try Self.fingerprint(current, previous, copy, fresh) == snapshot else {
            throw Problem.message("The project or returned files changed. Compare again before saving.")
        }
        for (name, file) in project.files {
            if case .asset(let digest) = file, fresh[name] == file, let data = bytes[name] {
                guard try library.vault.put(data) == digest else { throw Problem.message("Recheck \(name).") }
            }
        }
        try Task.checkCancellation()
        let saved = try library.save(record, base: plan.original.revision, author: "External edit", operation: operation)
        do { try copy?.acknowledge(incoming, receipt: saved.revision) }
        catch { throw Problem.message("Saved \(saved.revision.shortDigest). The local comparison record was unavailable. Compare again before continuing.") }
        return saved
    }
}


extension WorkingCopy {
    struct Summary: Encodable, Identifiable, Sendable {
        let id: UUID
        let revision: String
        let project: UUID
        let created: Date
        let folder: String
        var changes: Int?
        var issue: String?

        init(_ copy: WorkingCopy) {
            id = copy.id
            revision = copy.revision
            project = copy.record
            created = copy.created
            folder = copy.folder.path
        }
    }

    static func inspect(_ item: Saved, in library: Library) throws -> [Summary] {
        try list(item, in: library).map { copy in
            try Task.checkCancellation()
            var entry = Summary(copy)
            do { entry.changes = try ExternalComparison(in: library, project: item, copy: copy).plan.changes.count }
            catch { entry.issue = error.localizedDescription }
            return entry
        }
    }
}

extension CommandService {
    func working(_ request: Invocation, args: CommandArguments, state: LibraryState) throws -> Reply {
        let action = try args.argument(1)
        guard let item = try state.current[args.id(args.argument(2))], item.record.content.project != nil, !item.record.archived else {
            throw Problem.message("Choose a project in this workspace.")
        }
        if action == "list" { return try .success(WorkingCopy.inspect(item, in: library)) }
        guard try args.required("base") == item.revision else { throw Problem.message("Read the current version of the project.") }
        if action == "create" {
            let copy = try WorkingCopy.create(item, in: library, operation: request.operation)
            return try .success(WorkingCopy.Summary(copy))
        }
        let copy = try WorkingCopy.open(args.id(args.required("copy")), project: item.id, in: library)
        var check = try ExternalComparison(in: library, project: item, copy: copy)
        if action == "compare" {
            struct Difference: Encodable {
                var path: String
                var removed: Bool
                var bothChanged: Bool
                var resolution: String?
            }
            struct Review: Encodable {
                var snapshot: String
                var changes: [Difference]
                var copy: WorkingCopy.Summary
            }
            let files = check.plan.changes.map {
                Difference(path: $0.path, removed: $0.incoming == nil, bothChanged: $0.conflict, resolution: $0.choice?.rawValue)
            }
            return try .success(Review(snapshot: check.snapshot, changes: files, copy: WorkingCopy.Summary(copy)))
        }
        guard action == "apply", try args.required("snapshot") == check.snapshot else {
            throw Problem.message("Compare the latest project and working files before applying.")
        }
        var choices = try Codec.decode([String: String].self, (args.option("choices") ?? "{}").utf8Data)
        for index in check.plan.changes.indices {
            let path = check.plan.changes[index].path
            if let choice = choices.removeValue(forKey: path) {
                switch choice {
                case "local": check.plan.changes[index].choice = .local
                case "incoming": check.plan.changes[index].choice = .incoming
                default: throw Problem.message("Use local or incoming for \(path).")
                }
            }
        }
        guard choices.isEmpty else { throw Problem.message("Only choose files listed in the comparison.") }
        return try .success(RecordSummary(check.apply(in: library, operation: request.operation), full: true))
    }
}

