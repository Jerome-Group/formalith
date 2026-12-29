import Foundation

public struct LeanDeclaration: Sendable {
    public enum Status: String, Sendable {
        case kernelChecked
        case containsHoles
        case dependsOnExtraAxioms
        case notATheorem
    }

    public let name: String
    public let statement: String
    public let matchesTarget: Bool?
    public let axioms: [String]
    public let status: Status
}

public struct LeanCheck: Sendable {
    public let path: String
    public let leanVersion: String?
    public let dependencies: [String]
    public let mathlibManifestRevision: String?
    public let mathlibCheckoutRevision: String?
    public let diagnostics: [EngineDiagnostic]
    public let declaration: LeanDeclaration?
    public let run: ToolRun
    public let auditRun: ToolRun?

    public var fileChecked: Bool { run.succeeded && !diagnostics.contains { $0.severity == .error && $0.location != nil } }
    public var containsHoles: Bool {
        declaration?.status == .containsHoles
            || diagnostics.contains { $0.message.contains("declaration uses 'sorry'") }
    }
}

private struct LeanCompilerMessage: Decodable {
    struct Position: Decodable {
        let line: Int
        let column: Int
    }

    let severity: String
    let data: String
    let pos: Position
    let fileName: String
}

private struct LeanAudit: Decodable {
    let theorem: Bool
    let matchesTarget: Bool?
    let type: String
    let unsafe: Bool
    let axioms: [String]
}

extension Engines {
    public func checkLean(
        source: String,
        project: URL,
        declaration: String? = nil,
        target: String? = nil,
        path: String = "Main.lean",
        files: [String: Data] = [:],
        limits: RunLimits = .init(timeout: 180)
    ) async throws -> LeanCheck {
        try Scratch.validate(path)
        if let target, declaration == nil || target.utf8.count > 8192 || target.contains("\0") {
            throw EngineError.invalidInput("A target needs a named declaration and a type of at most 8192 bytes.")
        }
        if let declaration {
            guard declaration.utf8.count <= 512, declaration.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({
                guard let first = $0.first, first.isLetter || first == "_" else { return false }
                return $0.allSatisfy { $0.isLetter || $0.isNumber || "_'!?₀₁₂₃₄₅₆₇₈₉".contains($0) }
            }), !declaration.isEmpty else {
                throw EngineError.invalidInput("Enter the qualified name of the Lean declaration.")
            }
        }
        let project = try LeanProject(project, configuration: configuration)
        let snapshot = try LeanSnapshot(source: source, path: path, files: files, limits: limits)
        defer { snapshot.scratch.remove() }
        let dependencies = try await snapshot.dependencies(in: project)
        let run = try await snapshot.compile(dependencies, in: project, includeMain: true, audit: declaration != nil)
        var diagnostics = leanDiagnostics(run, snapshot)
        diagnostics += runDiagnostic(run, operation: "Lean compilation", existing: diagnostics)
        let version = run.standardOutput.components(separatedBy: .newlines).first { $0.hasPrefix("Lean (version ") }

        var checked: LeanDeclaration?
        var auditRun: ToolRun?
        if run.succeeded, let declaration {
            let code = leanAuditSource(target: declaration, expected: target)
            let audit = try snapshot.scratch.file(LeanSnapshot.audit)
            try Data(code.utf8).write(to: audit, options: [.withoutOverwriting])
            if snapshot.remaining.timeout <= 0 {
                diagnostics.append(.init(.error, "Lean declaration audit exceeded its time limit."))
            } else {
                let modules = dependencies.map { String($0.dropLast(5)).replacingOccurrences(of: "/", with: ".") }
                let run = try await snapshot.run(project, script: #"""
                    leanchecker --silent "$@" FormalithSnapshot
                    exec lean --json --root="$root" "$root/FormalithAudit.lean"
                    """#, arguments: modules)
                auditRun = run
                let messages = compilerMessages(run)
                if run.succeeded, let receipt = messages.lazy.compactMap({
                    try? JSONDecoder().decode(LeanAudit.self, from: Data($0.data.utf8))
                }).first {
                    let status: LeanDeclaration.Status
                    if receipt.axioms.contains("sorryAx") {
                        status = .containsHoles
                    } else if !receipt.theorem || receipt.unsafe {
                        status = .notATheorem
                    } else if !Set(receipt.axioms).isSubset(of: ["propext", "Classical.choice", "Quot.sound"]) {
                        status = .dependsOnExtraAxioms
                    } else {
                        status = .kernelChecked
                    }
                    checked = LeanDeclaration(name: declaration, statement: receipt.type, matchesTarget: receipt.matchesTarget, axioms: receipt.axioms, status: status)
                } else {
                    diagnostics += messages.filter { $0.severity == "error" }.map {
                        .init(.error, "Declaration audit: \($0.data)")
                    }
                    if run.succeeded {
                        diagnostics.append(.init(.error, "The declaration audit returned no evidence."))
                    } else {
                        diagnostics += runDiagnostic(run, operation: "Lean declaration audit", existing: diagnostics)
                    }
                }
            }
        }

        let mathlib = project.mathlibPackage
        return LeanCheck(
            path: path, leanVersion: version, dependencies: dependencies, mathlibManifestRevision: mathlib?.revision,
            mathlibCheckoutRevision: await project.checkoutRevision(of: mathlib),
            diagnostics: diagnostics, declaration: checked, run: run, auditRun: auditRun
        )
    }
}

struct LeanProject {
    struct Package {
        let directory: URL
        let revision: String?
    }

    let directory: URL
    let environment: ToolEnvironment
    let lake: URL

    init(_ directory: URL, configuration: EngineConfiguration) throws {
        let manager = FileManager.default
        guard directory.isFileURL,
              ["lakefile.toml", "lakefile.lean"].contains(where: { manager.fileExists(atPath: directory.appendingPathComponent($0).path) }) else {
            throw EngineError.invalidInput("Select a Lake project containing lakefile.toml or lakefile.lean.")
        }
        self.directory = directory
        environment = ToolEnvironment(configuration: configuration, primary: configuration.lake?.deletingLastPathComponent())
        lake = try environment.executable("lake", configured: configuration.lake)
    }

    func run(_ arguments: [String], limits: RunLimits, exchange: (any ToolExchange)? = nil) async throws -> ToolRun {
        try await environment.run(lake, ["env"] + arguments, at: directory, limits: limits, exchange: exchange)
    }

    var mathlibPackage: Package? {
        let url = directory.appendingPathComponent("lake-manifest.json")
        guard let bytes = try? readArtifact(url, within: directory, limit: 4 * 1024 * 1024),
              let object = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              let packages = object["packages"] as? [[String: Any]],
              let mathlib = packages.first(where: { $0["name"] as? String == "mathlib" }) else { return nil }
        let packagePath = object["packagesDir"] as? String ?? ".lake/packages"
        guard (try? Scratch.validate(packagePath)) != nil else { return nil }
        return Package(directory: directory.appendingPathComponent(packagePath).appendingPathComponent("mathlib"),
                       revision: mathlib["rev"] as? String)
    }

    func checkoutRevision(of package: Package?) async -> String? {
        guard !Task.isCancelled, let package,
              FileManager.default.fileExists(atPath: package.directory.appendingPathComponent(".git").path),
              let git = try? environment.executable("git"),
              let run = try? await environment.run(
                  git, ["rev-parse", "--verify", "HEAD"], at: package.directory,
                  limits: .init(timeout: 1, maximumOutputBytes: 4096)
              ), run.succeeded else { return nil }
        return run.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

func leanDiagnostics(_ run: ToolRun, _ snapshot: LeanSnapshot) -> [EngineDiagnostic] {
    compilerMessages(run).map { message in
        EngineDiagnostic(
            .init(rawValue: message.severity) ?? .information,
            message.data,
            location: message.pos.line > 0
                ? SourceLocation(path: snapshot.displayPath(message.fileName), line: message.pos.line, column: message.pos.column + 1)
                : nil
        )
    }
}

private func compilerMessages(_ run: ToolRun) -> [LeanCompilerMessage] {
    let decoder = JSONDecoder()
    return run.standardOutput.split(separator: "\n").compactMap {
        try? decoder.decode(LeanCompilerMessage.self, from: Data($0.utf8))
    }
}

private func leanAuditSource(target: String, expected: String?) -> String {
    let escaped = (expected ?? "").replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n")
        .replacingOccurrences(of: "\r", with: "\\r").replacingOccurrences(of: "\t", with: "\\t")
    return """
    import Lean
    import FormalithSnapshot

    open Lean in
    run_cmd Elab.Command.liftTermElabM do
      let env ← getEnv
      let target := `\(target)
      let some info := env.find? target
        | throwError "No declaration with that name is visible. Use its fully qualified name."
      let owner := env.getModuleIdxFor? target |>.bind (env.header.moduleNames[·]!)
      unless owner == some `FormalithSnapshot do
        throwError "The declaration comes from a dependency."
      let asked := "\(escaped)"
      let matched ← if asked.isEmpty then pure none else do
        let .ok stx := Parser.runParserCategory env \u{60}term asked
          | throwError "Cannot parse the target. Enter the whole type with qualified names."
        let expected ← Elab.Term.elabType stx
        Elab.Term.synthesizeSyntheticMVarsNoPostponing
        let expected ← instantiateMVars expected
        if expected.hasMVar || expected.hasSorry then throwError "The target contains unresolved placeholders."
        pure (some (← Meta.isDefEq info.type expected))
      let type ← Meta.ppExpr info.type
      let axioms ← collectAxioms target
      logInfo <| toString <| Json.mkObj [
        ("theorem", toJson info.isTheorem),
        ("matchesTarget", toJson matched),
        ("type", toJson (toString type)),
        ("unsafe", toJson info.isUnsafe),
        ("axioms", toJson (axioms.map Name.toString))]
    """
}
