import Foundation

struct RunBundle: Codable, Sendable {
    static let filename = "formalith-run.json"
    var format = 1
    var title: String
    var language: Project.Kind
    var entry: String
    var declaration: String
    var target: String?
    var action: String
    var status: ResultRecord.State
    var started, finished: Date
    var environment: String
    var output: String
    var diagnostics: String
    var comparison: ResultRecord.Comparison?
    var omittedInputs: Int
    var hashes: [String: String]

    func validate(files: [String: Data]) throws {
        guard format == 1, omittedInputs >= 0, hashes["inputs/" + entry] != nil,
              Set(files.keys) == Set(hashes.keys).union([Self.filename]),
              hashes.keys.allSatisfy({ $0.hasPrefix("inputs/") || $0.hasPrefix("outputs/") || $0 == "receipt.json" }) else {
            throw Problem.message("This run folder is incomplete or has an unsupported format.")
        }
        for (name, digest) in hashes {
            try Project.checkPath(name)
            guard files[name]?.digest == digest else { throw Problem.message("The run file \(name) has changed.") }
        }
    }
}

extension Transfer {
    func runProject(_ item: Saved) throws -> Project {
        guard case .result(let result) = item.record.content, let input = result.input,
              var project = try library.dereference(input).record.content.project else {
            throw Problem.message("The exact input project is unavailable.")
        }
        project.files[project.root] = .text(result.source)
        return project
    }

    func runFiles(_ item: Saved, including selected: Set<String>?) throws -> [String: Data] {
        guard case .result(let result) = item.record.content else { throw Problem.message("Choose a saved run.") }
        let project = try runProject(item)
        let include = (selected ?? Set(project.files.keys)).union([project.root])
        guard include.isSubset(of: project.files.keys) else { throw Problem.message("An input file is absent from this run.") }
        var files: [String: Data] = [:]
        for (name, file) in project.files where include.contains(name) {
            files["inputs/" + name] = try library.data(file)
        }
        for (name, digest) in result.files {
            files["outputs/" + name] = try library.vault.data(digest)
        }
        if let hash = result.execution { files["receipt.json"] = try library.vault.data(hash) }
        let manifest = RunBundle(title: item.title, language: project.language, entry: project.root,
                                 declaration: project.declaration, target: project.proofTarget, action: result.action,
                                 status: result.state, started: result.started, finished: result.finished,
                                 environment: result.environment, output: result.output, diagnostics: result.diagnostics,
                                 comparison: result.comparison, omittedInputs: project.files.count - include.count,
                                 hashes: files.mapValues(\.digest))
        files[RunBundle.filename] = try Codec.encode(manifest, pretty: true)
        try manifest.validate(files: files)
        return files
    }

    func importRun(_ files: [String: FileValue], goal: UUID?) throws -> Record {
        let data = try files.mapValues(library.data)
        guard let descriptor = data[RunBundle.filename] else { throw Problem.message("Missing run description.") }
        let manifest = try Codec.decode(RunBundle.self, descriptor)
        try manifest.validate(files: data)
        var inputs: [String: FileValue] = [:], supplied: [String: String] = [:]
        for (name, bytes) in data {
            if name.hasPrefix("inputs/") {
                let relative = String(name.dropFirst("inputs/".count))
                inputs[relative] = try library.readFile(bytes, name: relative)
            } else {
                supplied[name] = try library.vault.put(bytes)
            }
        }
        var project = try project(files: inputs, root: manifest.entry)
        guard project.language == manifest.language else { throw Problem.message("The entry file and declared language disagree.") }
        project.declaration = manifest.declaration
        project.proofTarget = manifest.target
        project.suppliedRun = supplied
        return Record(title: manifest.title, content: .project(project), goals: goal.map { [$0] } ?? [])
    }
}
