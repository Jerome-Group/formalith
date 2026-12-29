import Foundation

struct LeanSnapshot {
    let scratch: Scratch
    let entry: String
    let sources: [String]
    private let deadline: ContinuousClock.Instant
    private let limits: RunLimits

    static let main = "FormalithSnapshot.lean"
    static let audit = "FormalithAudit.lean"

    init(source: String, path: String, files: [String: Data], limits: RunLimits) throws {
        self.limits = limits
        deadline = .now.advanced(by: .seconds(limits.timeout))
        entry = path
        var modules = files.filter { $0.key.hasSuffix(".lean") && $0.key != path && ($0.key as NSString).lastPathComponent != "lakefile.lean" }
        guard modules.count <= 256, modules[Self.main] == nil, modules[Self.audit] == nil else {
            throw EngineError.invalidInput("Use up to 256 companion Lean files. FormalithSnapshot and FormalithAudit are reserved.")
        }
        sources = modules.keys.sorted()
        modules[Self.main] = Data(source.utf8)
        scratch = try Scratch(files: modules)
    }

    var remaining: RunLimits {
        let time = ContinuousClock.now.duration(to: deadline).components
        return .init(timeout: max(0, Double(time.seconds) + Double(time.attoseconds) / 1e18),
                     maximumOutputBytes: limits.maximumOutputBytes, maximumArtifactBytes: limits.maximumArtifactBytes)
    }

    func displayPath(_ file: String) -> String {
        let prefix = scratch.root.path + "/"
        guard file.hasPrefix(prefix) else { return entry }
        let relative = String(file.dropFirst(prefix.count))
        return relative == Self.main ? entry : relative
    }

    func run(_ project: LeanProject, script: String, arguments: [String]) async throws -> ToolRun {
        try await runTool(command(project, script: script, arguments: arguments))
    }

    func command(_ project: LeanProject, script: String, arguments: [String] = []) throws -> ToolCommand {
        let budget = remaining
        guard budget.timeout > 0 else { throw EngineError.launch("Lean exceeded its time limit.") }
        let setup = #"""
        set -e
        root="$1"
        shift
        export LEAN_PATH="$root:$LEAN_PATH"
        export LEAN_SRC_PATH="$root:$LEAN_SRC_PATH"
        """#
        return ToolCommand(executable: project.lake,
                           arguments: ["env", "/bin/sh", "-c", setup + "\n" + script, "formalith", scratch.root.path] + arguments,
                           directory: project.directory, environment: project.environment.variables, limits: budget)
    }

    func dependencies(in project: LeanProject) async throws -> [String] {
        guard !sources.isEmpty else { return [] }
        let names = [Self.main] + sources
        let result = try await run(project, script: #"""
            for file do
                printf '\036%s\n' "$file"
                lean --deps --root="$root" "$root/$file" || :
            done
            """#, arguments: names)
        guard result.succeeded else {
            throw EngineError.launch(result.standardError.isEmpty ? "Lean could not finish reading imports." : result.standardError)
        }
        let modules = Dictionary(uniqueKeysWithValues: names.map {
            (scratch.root.appendingPathComponent($0).deletingPathExtension().appendingPathExtension("olean").path, $0)
        })
        var edges: [String: [String]] = [:]
        for section in result.standardOutput.split(separator: "\u{1e}") {
            let lines = section.split(separator: "\n").map(String.init)
            if let file = lines.first, names.contains(file) {
                edges[file] = lines.dropFirst().compactMap { modules[$0] }
            }
        }
        var order: [String] = []
        var active = Set<String>()
        func visit(_ file: String) throws {
            if order.contains(file) { return }
            guard active.insert(file).inserted else {
                throw EngineError.invalidInput("Import cycle through \(file == Self.main ? entry : file).")
            }
            for next in edges[file] ?? [] { try visit(next) }
            active.remove(file)
            if file != Self.main { order.append(file) }
        }
        try visit(Self.main)
        return order
    }

    func compile(_ dependencies: [String], in project: LeanProject, includeMain: Bool, audit: Bool) async throws -> ToolRun {
        let command = #"""
        lean --version
        for file do
            lean --json --root="$root" -o "$root/$file.olean" "$root/$file.lean"
        done
        """#
        var script = command
        if includeMain {
            let output = audit ? #" -o "$root/FormalithSnapshot.olean""# : ""
            script += "\n" + #"exec lean --json --root="$root""# + output + #" "$root/FormalithSnapshot.lean""#
        }
        return try await run(project, script: script, arguments: dependencies.map { String($0.dropLast(5)) })
    }
}
