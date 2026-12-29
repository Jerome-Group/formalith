import Engines
import Foundation
import Vault

struct RunOutput: Sendable {
    var record: Record
    var tex: TeXBuild?
    var diagnostics: [EngineDiagnostic] = []

    var result: ResultRecord {
        guard case .result(let value) = record.content else { preconditionFailure("Run output must contain a result") }
        return value
    }
}

extension EngineDiagnostic {
    var description: String {
        let label = location.map { "\($0.path):\($0.line) " } ?? ""
        return "\(label)\(severity.rawValue): \(message)"
    }
}

struct Runner: Sendable {
    let library: Library
    let engines: Engines
    let leanProject: URL

    init(_ library: Library) {
        self.library = library
        engines = Device.engines
        leanProject = Device.leanProject
    }

    func calculate(_ text: String, goal: UUID?) async throws -> RunOutput {
        let calculation = try await engines.calculate(text)
        return try output(action: "Calculation", source: text, run: calculation.run,
                          success: calculation.value != nil && calculation.run.succeeded,
                          diagnostics: calculation.diagnostics, value: calculation.value ?? "",
                          versions: calculation.versions, files: calculation.latex.map { ["value.tex": $0.utf8Data] } ?? [:],
                          goals: goal.map { [$0] } ?? [], title: text.clipped(66))
    }

    func execute(_ item: Saved, through cell: Int? = nil, kernel: String? = nil) async throws -> RunOutput {
        guard case .project(let project) = item.record.content,
              let text = project.files[project.root]?.text else { throw Problem.message("Choose a runnable project.") }
        let files = try library.files(project)
        let input = item.reference(file: project.root)
        let tasks = item.record.goals
        let title = item.title
        switch project.language {
        case .manuscript:
            let build = try await engines.compileTeX(files: files, root: project.root, limits: .init(timeout: 120))
            var outputs: [String: Data] = [:]
            outputs[build.succeeded ? "manuscript.pdf" : "partial.pdf"] = build.pdf
            outputs["manuscript.synctex.gz"] = build.syncTeX
            outputs["build.log"] = build.log?.utf8Data
            let versions = ["latexmk": build.latexmkVersion, "TeX": build.texEngineVersion].compactMapValues { $0 }
            var result = try output(action: "LaTeX build", source: text, run: build.run, success: build.succeeded,
                                    diagnostics: build.diagnostics, value: build.succeeded ? "PDF compiled" : "Build failed",
                                    versions: versions, files: outputs, goals: tasks, title: title, input: input)
            result.tex = build
            return result
        case .script, .sage:
            let experiment = try Experiment.read(project)
            let language: ScriptLanguage = project.language == .sage ? .sage : .python
            let result = try await engines.runScript(text, language: language, files: files, path: project.root, limits: .init(timeout: 180))
            var outputs = [String: Data]()
            for artifact in result.artifacts { outputs[artifact.name] = artifact.data }
            var completed = try output(action: project.language.rawValue, source: text, run: result.run, success: result.run.succeeded,
                              diagnostics: result.diagnostics, value: result.run.standardOutput,
                              versions: result.versions, files: outputs, goals: tasks, title: title, input: input)
            if result.run.succeeded, let experiment, case .result(var saved) = completed.record.content {
                saved.comparison = experiment.compare(saved.output)
                completed.record.content = .result(saved)
            }
            return completed
        case .notebook:
            let contents = try NotebookDocument(text)
            let bytes = try contents.data(through: cell, clearOutputs: true)
            let run = try await engines.runNotebook(bytes, files: files.filter { $0.key != project.root }, kernel: kernel,
                                                    limits: .init(timeout: 300))
            var versions = run.versions
            versions["kernel"] = run.kernel
            let name = cell.map { "Notebook through cell \($0 + 1)" } ?? "Notebook"
            return try output(action: name, source: String(decoding: bytes, as: UTF8.self), run: run.run,
                              success: run.run.succeeded && run.notebook != nil, diagnostics: run.diagnostics,
                              value: run.run.succeeded ? "Executed in a clean kernel" : "Execution stopped",
                              versions: versions, files: run.notebook.map { ["output.ipynb": $0] } ?? [:],
                              goals: tasks, title: title, input: input)
        case .lean:
            let checked = try await engines.checkLean(source: text, project: leanProject, declaration: project.declaration.nonempty,
                                                      target: project.proofTarget?.nonempty, path: project.root, files: files,
                                                      limits: .init(timeout: 300))
            var details = [String]()
            let verified = checked.fileChecked && !checked.containsHoles
            var trusted = verified
            if let theorem = checked.declaration {
                details.append(theorem.name + " : " + theorem.statement)
                details.append("Axioms: " + (theorem.axioms.isEmpty ? "none" : theorem.axioms.joined(separator: ", ")))
                switch theorem.status {
                case .kernelChecked: details.append("Checked declaration with standard axioms.")
                case .containsHoles: details.append("Unfinished declaration. A proof hole remains.")
                case .dependsOnExtraAxioms: details.append("Conditional on additional axioms.")
                case .notATheorem: details.append("This declaration is not a theorem.")
                }
                trusted = verified && theorem.status == .kernelChecked
                if let target = project.proofTarget?.nonempty {
                    details.append("Requested type: " + target)
                    let matches = theorem.matchesTarget == true
                    details.append(matches ? "The types are definitionally equal." : "Target not established. Check the actual theorem type.")
                    trusted = trusted && matches
                } else {
                    details.append("No separate target was supplied. Compare the type with your intended claim.")
                }
            } else if project.declaration.nonempty != nil {
                trusted = false
                details.append("The named theorem could not be verified.")
            } else {
                details.append(checked.fileChecked ? "File elaborated. Select a theorem to inspect axioms." : "Elaboration failed.")
            }
            if !checked.dependencies.isEmpty { details.append("Local imports: " + checked.dependencies.joined(separator: ", ")) }
            if checked.containsHoles { details.append("The file contains unresolved proof holes.") }
            if let claim = project.basis {
                details.append("Informal source: \(claim.record) @ \(claim.revision) \(claim.locator). Review whether the statement captures the intended claim.")
            }
            let versions = ["Lean": checked.leanVersion, "Mathlib manifest": checked.mathlibManifestRevision,
                            "Mathlib checkout": checked.mathlibCheckoutRevision].compactMapValues { $0 }
            if checked.mathlibManifestRevision != checked.mathlibCheckoutRevision {
                details.append("Mathlib checkout differs from the manifest. Confirm the active project.")
                trusted = false
            }
            var files: [String: Data] = [:]
            if let audit = checked.auditRun {
                files["declaration.log"] = audit.stdout + audit.stderr
            }
            var result = try output(action: "Lean check", source: text, run: checked.run, success: trusted,
                              diagnostics: checked.diagnostics, value: details.joined(separator: "\n"),
                              versions: versions, files: files, goals: tasks, title: title, input: input,
                              incomplete: checked.fileChecked && !trusted)
            if let audit = checked.auditRun, case .result(var saved) = result.record.content {
                saved.finished = audit.finishedAt
                if audit.outcome == .cancelled { saved.state = .cancelled }
                result.record.content = .result(saved)
            }
            return result
        }
    }


    private struct Execution: Codable {
        var program: String
        var arguments: [String]
        var exit: String
        var stdout: Data
        var stderr: Data
        var versions: [String: String]
    }

    private func output(action: String, source: String, run: ToolRun, success: Bool,
                        diagnostics: [EngineDiagnostic], value: String, versions: [String: String],
                        files: [String: Data], goals: [UUID], title: String,
                        input: Reference? = nil, incomplete: Bool = false) throws -> RunOutput {
        var state: ResultRecord.State = success ? .completed : (incomplete ? .incomplete : .failed)
        if run.outcome == .cancelled { state = .cancelled }
        var messages = diagnostics.map(\.description)
        if !run.succeeded && !success && messages.isEmpty {
            messages.append(run.standardError.nonempty ?? run.standardOutput.nonempty ?? String(describing: run.outcome))
        }
        let execution = Execution(program: run.executable.lastPathComponent, arguments: run.arguments.map {
            if $0.hasPrefix("/") { return ($0 as NSString).lastPathComponent }
            if $0.contains("=/") { return String($0.prefix(while: { $0 != "=" })) + "=<scratch>" }
            return $0
        }, exit: String(describing: run.outcome), stdout: run.stdout, stderr: run.stderr, versions: versions)
        let receipt = try library.vault.put(Codec.encode(execution))
        let environment = versions.keys.sorted().compactMap { key in versions[key].map { "\(key) \($0)" } }.joined(separator: "\n")
        let record = try ResultRecord(input: input, source: source, action: action, started: run.startedAt,
                                      finished: run.finishedAt, state: state, output: value, diagnostics: messages.joined(separator: "\n"),
                                      environment: environment, files: files.mapValues(library.vault.put), execution: receipt)
        return RunOutput(record: Record(title: title, content: .result(record), goals: goals), diagnostics: diagnostics)
    }
}
