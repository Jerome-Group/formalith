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
    public let axioms: [String]
    public let status: Status
}

public struct LeanCheck: Sendable {
    public let path: String
    public let leanVersion: String?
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
    let type: String
    let unsafe: Bool
    let axioms: [String]
}

extension Engines {
    public func checkLean(
        source: String,
        project: URL,
        declaration: String? = nil,
        path: String = "Main.lean",
        limits: RunLimits = .init(timeout: 120)
    ) async throws -> LeanCheck {
        try Scratch.validate(path)
        if let declaration {
            guard declaration.utf8.count <= 512, declaration.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({
                guard let first = $0.first, first.isLetter || first == "_" else { return false }
                return $0.allSatisfy { $0.isLetter || $0.isNumber || "_'!?₀₁₂₃₄₅₆₇₈₉".contains($0) }
            }), !declaration.isEmpty else {
                throw EngineError.invalidInput("Enter the qualified name of the Lean declaration.")
            }
        }
        let project = try LeanProject(project, configuration: configuration)
        let scratch = try Scratch(files: ["FormalithSnapshot.lean": Data(source.utf8)])
        defer { scratch.remove() }
        let file = try scratch.file("FormalithSnapshot.lean")
        let olean = try scratch.file("FormalithSnapshot.olean")
        let elapsed = ContinuousClock()
        let start = elapsed.now
        let arguments = ["--json", "--root=\(scratch.root.path)"]
            + (declaration == nil ? [] : ["-o", olean.path]) + [file.path]
        let run = try await project.run(
            ["/bin/sh", "-c", #"lean --version && exec lean "$@""#, "formalith"] + arguments,
            limits: limits
        )
        var diagnostics = compilerMessages(run).map { message in
            EngineDiagnostic(
                .init(rawValue: message.severity) ?? .information,
                message.data,
                location: message.pos.line > 0
                    ? SourceLocation(path: path, line: message.pos.line, column: message.pos.column + 1)
                    : nil
            )
        }
        diagnostics += runDiagnostic(run, operation: "Lean compilation", existing: diagnostics)
        let version = run.standardOutput.components(separatedBy: .newlines).first { $0.hasPrefix("Lean (version ") }

        var checked: LeanDeclaration?
        var auditRun: ToolRun?
        if run.succeeded, let declaration {
            let code = leanAuditSource(target: declaration)
            let audit = try scratch.file("FormalithAudit.lean")
            try Data(code.utf8).write(to: audit, options: [.withoutOverwriting])
            let time = start.duration(to: elapsed.now).components
            let remaining = limits.timeout - Double(time.seconds) - Double(time.attoseconds) / 1e18
            if remaining <= 0 {
                diagnostics.append(.init(.error, "Lean declaration audit exceeded its time limit."))
            } else {
                let run = try await project.run(
                    [
                        "/bin/sh", "-c",
                        #"LEAN_PATH="$1${LEAN_PATH:+:$LEAN_PATH}"; export LEAN_PATH; shift; leanchecker --silent FormalithSnapshot && exec lean "$@""#,
                        "formalith", scratch.root.path, "--json", "--root=\(scratch.root.path)", audit.path,
                    ],
                    limits: .init(timeout: remaining, maximumOutputBytes: limits.maximumOutputBytes,
                                  maximumArtifactBytes: limits.maximumArtifactBytes)
                )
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
                    checked = LeanDeclaration(name: declaration, statement: receipt.type, axioms: receipt.axioms, status: status)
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
            path: path, leanVersion: version, mathlibManifestRevision: mathlib?.revision,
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

private func compilerMessages(_ run: ToolRun) -> [LeanCompilerMessage] {
    let decoder = JSONDecoder()
    return run.standardOutput.split(separator: "\n").compactMap {
        try? decoder.decode(LeanCompilerMessage.self, from: Data($0.utf8))
    }
}

private func leanAuditSource(target: String) -> String {
    """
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
      let type ← Meta.ppExpr info.type
      let axioms ← collectAxioms target
      logInfo <| toString <| Json.mkObj [
        ("theorem", toJson info.isTheorem),
        ("type", toJson (toString type)),
        ("unsafe", toJson info.isUnsafe),
        ("axioms", toJson (axioms.map Name.toString))]
    """
}
