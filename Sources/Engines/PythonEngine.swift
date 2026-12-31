import Foundation

public enum ScriptLanguage: String, Sendable {
    case python, sage
}

public struct EngineArtifact: Sendable {
    public let name: String
    public let mediaType: String
    public let data: Data
}

public struct CalculationResult: Sendable {
    public let expression: String
    public let value: String?
    public let latex: String?
    public let work: String?
    public let script: String?
    public let versions: [String: String]
    public let diagnostics: [EngineDiagnostic]
    public let run: ToolRun
}

public struct ScriptResult: Sendable {
    public let language: ScriptLanguage
    public let artifacts: [EngineArtifact]
    public let versions: [String: String]
    public let diagnostics: [EngineDiagnostic]
    public let run: ToolRun
}

public struct NotebookResult: Sendable {
    /// Includes the outputs of cells completed before a terminal failure, when available.
    public let notebook: Data?
    public let kernel: String?
    public let versions: [String: String]
    public let diagnostics: [EngineDiagnostic]
    public let run: ToolRun
}

private struct PythonReceipt: Decodable {
    let versions: [String: String]
    let value: String?
    let latex: String?
    let work: String?
    let script: String?
    let kernel: String?
    let error: String?
}

extension Engines {
    /// Evaluates arithmetic and a bounded set of named SymPy operations.
    public func calculate(_ expression: String, limits: RunLimits = .init(timeout: 15)) async throws -> CalculationResult {
        guard !expression.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, expression.utf8.count <= CalculatorLanguage.byteLimit else {
            throw EngineError.invalidInput("Enter a mathematical expression of at most 4,096 bytes.")
        }
        let worker = try Scratch(files: ["driver.py": Data(calculatorDriver.utf8), "expression": Data(expression.utf8)])
        defer { worker.remove() }
        let environment = pythonEnvironment
        let python = try environment.executable("python3", configured: configuration.python)
        let run = try await environment.run(
            python, ["-I", "-u", "driver.py", "expression", "result.json"], at: worker.root, limits: limits
        )
        var diagnostics: [EngineDiagnostic] = []
        let receipt = pythonReceipt(worker, limit: limits.maximumArtifactBytes, diagnostics: &diagnostics)
        diagnostics += runDiagnostic(run, operation: "Calculation", existing: diagnostics)
        if run.succeeded, receipt?.value == nil {
            diagnostics.append(.init(.error, "The calculation returned no result."))
        }
        return CalculationResult(
            expression: expression, value: receipt?.value, latex: receipt?.latex, work: receipt?.work, script: receipt?.script, versions: receipt?.versions ?? [:],
            diagnostics: diagnostics, run: run
        )
    }

    public func runScript(
        _ source: String,
        language: ScriptLanguage = .python,
        files: [String: Data] = [:],
        path: String? = nil,
        limits: RunLimits = .init(timeout: 120)
    ) async throws -> ScriptResult {
        let sourcePath = path ?? (language == .sage ? "main.sage" : "main.py")
        var capturedInputs = files
        capturedInputs[sourcePath] = Data(source.utf8)
        let project = try Scratch(files: capturedInputs)
        defer { project.remove() }
        let driver = plotDriver(scriptDriver, prepareFonts: refersToPlotting(source))
        let worker = try Scratch(files: ["driver.py": Data(driver.utf8)])
        defer { worker.remove() }
        let artifacts = try Scratch()
        defer { artifacts.remove() }
        let environment = switch language {
        case .python: pythonEnvironment
        case .sage: ToolEnvironment(configuration: configuration, primary: configuration.sage?.deletingLastPathComponent())
        }
        let command: URL
        let prefix: [String]
        switch language {
        case .python:
            command = try environment.executable("python3", configured: configuration.python)
            prefix = []
        case .sage:
            let sage = try environment.executable("sage", configured: configuration.sage)
            let sibling = sage.resolvingSymlinksInPath().deletingLastPathComponent().appendingPathComponent("python")
            if FileManager.default.isExecutableFile(atPath: sibling.path) {
                command = sibling
                prefix = []
            } else {
                command = sage
                prefix = ["-python"]
            }
        }
        let run = try await environment.run(
            command,
            prefix + ["-I", "-u", try worker.file("driver.py").path, try project.file(sourcePath).path,
                      try worker.file("result.json").path, artifacts.root.path, language.rawValue],
            at: project.root, limits: limits,
            variables: ["MPLBACKEND": "Agg", "MPLCONFIGDIR": try worker.file("matplotlib").path]
        )
        var diagnostics: [EngineDiagnostic] = []
        let receipt = pythonReceipt(worker, limit: limits.maximumArtifactBytes, diagnostics: &diagnostics)
        diagnostics += runDiagnostic(run, operation: "Script", existing: diagnostics)
        let captured = collectArtifacts(artifacts, project: project, capturedPaths: Set(capturedInputs.keys),
                                        byteLimit: limits.maximumArtifactBytes, diagnostics: &diagnostics)
        return ScriptResult(language: language, artifacts: captured, versions: receipt?.versions ?? [:],
                            diagnostics: diagnostics, run: run)
    }

    public func runNotebook(
        _ notebook: Data,
        files: [String: Data] = [:],
        kernel: String? = nil,
        limits: RunLimits = .init(timeout: 120)
    ) async throws -> NotebookResult {
        if let kernel, !kernel.isEmpty {
            guard kernel.utf8.count <= 128, kernel.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }) else {
                throw EngineError.invalidInput("The notebook kernel name contains unsupported characters.")
            }
        }
        let project = try Scratch(files: files)
        defer { project.remove() }
        let driver = plotDriver(notebookDriver, prepareFonts: notebookRefersToPlotting(notebook, kernel: kernel))
        let worker = try Scratch(files: ["driver.py": Data(driver.utf8), "input.ipynb": notebook])
        defer { worker.remove() }
        let environment = pythonEnvironment
        let python = try environment.executable("python3", configured: configuration.python)
        let output = try worker.file("output.ipynb")
        let run = try await environment.run(
            python,
            ["-I", "-u", try worker.file("driver.py").path, try worker.file("input.ipynb").path,
             output.path, try worker.file("result.json").path, kernel ?? "", String(limits.timeout)],
            at: project.root, limits: limits,
            variables: [
                "MPLBACKEND": "module://matplotlib_inline.backend_inline",
                "MPLCONFIGDIR": try worker.file("matplotlib").path,
                "JUPYTER_RUNTIME_DIR": try worker.file("runtime").path,
                "IPYTHONDIR": try worker.file("ipython").path,
            ]
        )
        var diagnostics: [EngineDiagnostic] = []
        let receipt = pythonReceipt(worker, limit: limits.maximumArtifactBytes, diagnostics: &diagnostics)
        diagnostics += runDiagnostic(run, operation: "Notebook", existing: diagnostics)
        let executed: Data?
        do {
            executed = try readArtifact(output, within: worker.root, limit: limits.maximumArtifactBytes)
        } catch {
            executed = nil
            diagnostics.append(.init(.error, error.localizedDescription))
        }
        if run.succeeded, executed == nil, !diagnostics.contains(where: { $0.severity == .error }) {
            diagnostics.append(.init(.error, "Jupyter returned no executed notebook."))
        }
        return NotebookResult(notebook: executed, kernel: receipt?.kernel, versions: receipt?.versions ?? [:],
                              diagnostics: diagnostics, run: run)
    }

    private var pythonEnvironment: ToolEnvironment {
        ToolEnvironment(configuration: configuration, primary: configuration.python?.deletingLastPathComponent())
    }
}

private func pythonReceipt(_ worker: Scratch, limit: Int, diagnostics: inout [EngineDiagnostic]) -> PythonReceipt? {
    do {
        guard let data = try readArtifact(try worker.file("result.json"), within: worker.root, limit: min(limit, 1024 * 1024)) else {
            return nil
        }
        let receipt = try JSONDecoder().decode(PythonReceipt.self, from: data)
        if let error = receipt.error { diagnostics.append(.init(.error, error)) }
        return receipt
    } catch {
        diagnostics.append(.init(.error, "Could not read the tool receipt. \(error.localizedDescription)"))
        return nil
    }
}

private func collectArtifacts(
    _ directory: Scratch,
    project: Scratch,
    capturedPaths: Set<String>,
    byteLimit: Int,
    diagnostics: inout [EngineDiagnostic]
) -> [EngineArtifact] {
    let manager = FileManager.default
    let types = ["png": "image/png", "svg": "image/svg+xml", "pdf": "application/pdf", "jpeg": "image/jpeg", "jpg": "image/jpeg",
                 "csv": "text/csv", "json": "application/json", "txt": "text/plain"]
    var candidates: [(file: URL, root: URL, name: String)] = []
    do {
        let files = try manager.contentsOfDirectory(at: directory.root, includingPropertiesForKeys: [.isRegularFileKey])
        candidates = files.map { ($0, directory.root, $0.lastPathComponent) }
        let filesInProject = try manager.contentsOfDirectory(at: project.root, includingPropertiesForKeys: [.isRegularFileKey])
        let generated = filesInProject.filter {
            types[$0.pathExtension.lowercased()] != nil && !capturedPaths.contains($0.lastPathComponent)
        }
        let artifactNames = Set(candidates.map(\.name))
        candidates += generated.filter { !artifactNames.contains($0.lastPathComponent) }
            .map { ($0, project.root, $0.lastPathComponent) }
    } catch {
        diagnostics.append(.init(.error, error.localizedDescription))
    }
    if candidates.count > 32 {
        diagnostics.append(.init(.warning, "Only the first 32 generated files were collected."))
    }
    var remaining = byteLimit
    return candidates.sorted { $0.name < $1.name }.prefix(32).compactMap { candidate in
        do {
            guard let data = try readArtifact(candidate.file, within: candidate.root, limit: remaining) else { return nil }
            remaining -= data.count
            return EngineArtifact(name: candidate.name,
                                  mediaType: types[candidate.file.pathExtension.lowercased()] ?? "application/octet-stream",
                                  data: data)
        } catch {
            diagnostics.append(.init(.warning, error.localizedDescription))
            return nil
        }
    }
}
