import Foundation

public struct TeXRepair: Equatable, Sendable {
    public struct LineEdit: Equatable, Sendable {
        public let location: SourceLocation
        public let original: String
        public let replacement: String
    }

    public let summary: String
    public let location: SourceLocation?
    public let edit: LineEdit?
}

public struct TeXPageLocation: Equatable, Sendable {
    /// One-based page number.
    public let page: Int
    /// Coordinates in PDF points, relative to the page's top-left corner.
    public let x: Double
    public let y: Double
}

public struct TeXBuild: Sendable {
    public let root: String
    public let pdf: Data?
    public let syncTeX: Data?
    public let log: String?
    public let latexmkVersion: String?
    public let texEngineVersion: String?
    public let diagnostics: [EngineDiagnostic]
    public let repairs: [TeXRepair]
    public let run: ToolRun

    public var isPartial: Bool { pdf != nil && !succeeded }
    public var succeeded: Bool { run.succeeded && pdf != nil && !diagnostics.contains { $0.severity == .error } }

    let capturedPaths: Set<String>
    let projectDirectory: URL
    public var navigation: TeXNavigation? {
        guard let pdf, let syncTeX else { return nil }
        return TeXNavigation(pdf: pdf, syncTeX: syncTeX, root: root, capturedPaths: capturedPaths, projectPath: projectDirectory.path)
    }
}

public struct TeXNavigation: Sendable {
    let pdf: Data
    let syncTeX: Data
    let root: String
    let capturedPaths: Set<String>
    public let projectPath: String

    public init(pdf: Data, syncTeX: Data, root: String, capturedPaths: Set<String>, projectPath: String) {
        self.pdf = pdf
        self.syncTeX = syncTeX
        self.root = root
        self.capturedPaths = capturedPaths
        self.projectPath = projectPath
    }

    var projectDirectory: URL { URL(fileURLWithPath: projectPath, isDirectory: true) }
    var sourceDirectory: URL { projectDirectory.appendingPathComponent(root).deletingLastPathComponent() }
}

extension Engines {
    public func compileTeX(
        files: [String: Data], root: String, limits: RunLimits = .init()
    ) async throws -> TeXBuild {
        try Scratch.validate(root)
        guard root.lowercased().hasSuffix(".tex"), files[root] != nil else {
            throw EngineError.invalidInput("Select a .tex root included in the captured files.")
        }
        let name = (root as NSString).lastPathComponent
        guard !name.hasPrefix("-"), name.unicodeScalars.allSatisfy({
            CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " ._+-()")).contains($0)
        }) else {
            throw EngineError.invalidInput("Rename the main TeX file using letters, numbers, spaces, periods, underscores or hyphens.")
        }
        let project = try Scratch(files: files)
        defer { project.remove() }
        let output = try Scratch()
        defer { output.remove() }
        let sourceDirectory = try project.file(root).deletingLastPathComponent()
        let environment = ToolEnvironment(configuration: configuration)
        let latexmk = try environment.executable("latexmk", configured: configuration.texBin?.appendingPathComponent("latexmk"))
        let kpsewhich = try environment.executable("kpsewhich", configured: configuration.texBin?.appendingPathComponent("kpsewhich"))
        let sandbox = try environment.executable("sandbox-exec", configured: URL(fileURLWithPath: "/usr/bin/sandbox-exec"))
        var jobEnvironment = [
            "HOME": output.root.path, "TMPDIR": output.root.path, "USER": NSUserName(),
            "openin_any": "p", "openout_any": "p",
        ]
        let setup = try await environment.run(
            kpsewhich, ["-var-value=TEXMFROOT"], at: output.root,
            limits: .init(timeout: 5, maximumOutputBytes: 32 * 1024), variables: jobEnvironment
        )
        let installedRoot = setup.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        let distribution = Scratch.canonical(URL(fileURLWithPath: installedRoot, isDirectory: true))
        guard setup.succeeded, installedRoot.hasPrefix("/"), distribution.path != "/",
              FileManager.default.fileExists(atPath: distribution.appendingPathComponent("texmf-dist", isDirectory: true).path) else {
            if setup.outcome == .cancelled { throw CancellationError() }
            throw EngineError.unavailable("Could not locate the TeX Live distribution. Check the configured TeX bin directory. " + setup.standardError)
        }

        let texBin = kpsewhich.resolvingSymlinksInPath().deletingLastPathComponent()
        guard texBin.path.hasPrefix(distribution.path + "/") else {
            throw EngineError.unavailable("Configure the bin directory inside the TeX Live distribution.")
        }
        jobEnvironment["PATH"] = [texBin.path, "/usr/bin", "/bin", "/usr/sbin", "/sbin"].joined(separator: ":")
        let canonicalProject = Scratch.canonical(project.root)
        let canonicalSource = Scratch.canonical(sourceDirectory)
        let canonicalOutput = Scratch.canonical(output.root)
        let run = try await environment.run(
            sandbox,
            ["-p", texSandboxProfile, "-D", "TEXROOT=\(distribution.path)", "-D", "SOURCE=\(canonicalProject.path)",
             "-D", "OUTPUT=\(canonicalOutput.path)",
             latexmk.path, "-norc", "-pdf", "-interaction=nonstopmode", "-file-line-error", "-synctex=1",
             "-no-shell-escape", "-outdir=\(canonicalOutput.path)", name],
            at: canonicalSource, limits: limits, variables: jobEnvironment
        )

        let job = (name as NSString).deletingPathExtension
        var artifactDiagnostics: [EngineDiagnostic] = []
        func artifact(_ suffix: String, limit: Int) -> Data? {
            do {
                return try readArtifact(try output.file(job + suffix), within: output.root, limit: limit)
            } catch {
                artifactDiagnostics.append(.init(.error, error.localizedDescription))
                return nil
            }
        }

        let bytes = artifact(".pdf", limit: limits.maximumArtifactBytes)
        let pdf: Data? = if let bytes, bytes.starts(with: Data("%PDF-".utf8)) { bytes } else { nil }
        let syncTeX = pdf == nil ? nil : artifact(".synctex.gz", limit: limits.maximumArtifactBytes)
        let log = artifact(".log", limit: limits.maximumOutputBytes).map { String(decoding: $0, as: UTF8.self) }
        let stdout = run.standardOutput
        let diagnostics = parseTeXDiagnostics(
            stdout + "\n" + run.standardError + "\n" + (log ?? ""),
            project: canonicalProject, directory: canonicalSource, root: root, paths: Set(files.keys)
        )
        let summary = runDiagnostic(run, operation: "TeX build", existing: diagnostics)
        if run.succeeded, pdf == nil {
            artifactDiagnostics.append(.init(.error, "LaTeX completed without producing a readable PDF."))
        }
        return TeXBuild(
            root: root, pdf: pdf, syncTeX: syncTeX, log: log,
            latexmkVersion: stdout.components(separatedBy: .newlines).first { $0.contains("This is Latexmk") },
            texEngineVersion: (log ?? stdout).components(separatedBy: .newlines).first { $0.hasPrefix("This is pdfTeX") },
            diagnostics: diagnostics + artifactDiagnostics + summary,
            repairs: recommendTeXRepairs(diagnostics, files: files),
            run: run, capturedPaths: Set(files.keys), projectDirectory: canonicalProject
        )
    }

    public func texToPDF(
        build: TeXNavigation, path: String, line: Int, column: Int = 1
    ) async throws -> TeXPageLocation? {
        guard build.capturedPaths.contains(path), line >= 1, column >= 1 else {
            throw EngineError.invalidInput("Select a location in a source file from this TeX build.")
        }
        let capturedInput = build.projectDirectory.appendingPathComponent(path).path
        let records = try await syncTeXRecords(build: build, arguments: { pdf in
            ["view", "-i", "\(line):\(column):\(capturedInput)", "-o", pdf]
        })
        for fields in records {
            guard let page = fields["Page"].flatMap(Int.init), page > 0,
                  let x = fields["x"].flatMap(Double.init), x.isFinite,
                  let y = fields["y"].flatMap(Double.init), y.isFinite else { continue }
            return TeXPageLocation(page: page, x: x, y: y)
        }
        return nil
    }

    public func pdfToTeX(build: TeXNavigation, page: Int, x: Double, y: Double) async throws -> SourceLocation? {
        guard page >= 1, x.isFinite, y.isFinite else {
            throw EngineError.invalidInput("Select a finite point on a one-based PDF page.")
        }
        let records = try await syncTeXRecords(build: build, arguments: { pdf in
            ["edit", "-o", "\(page):\(x):\(y):\(pdf)"]
        })
        for fields in records {
            guard let input = fields["Input"], let line = fields["Line"].flatMap(Int.init), line > 0,
                  let path = projectPath(input, project: build.projectDirectory, directory: build.sourceDirectory, paths: build.capturedPaths) else {
                continue
            }
            let column = fields["Column"].flatMap(Int.init).flatMap { $0 > 0 ? $0 : nil }
            return SourceLocation(path: path, line: line, column: column)
        }
        return nil
    }

    private func syncTeXRecords(
        build: TeXNavigation, arguments: (String) -> [String]
    ) async throws -> [[String: String]] {
        try Scratch.validate(build.root)
        guard build.capturedPaths.contains(build.root), build.projectPath.hasPrefix("/") else {
            throw EngineError.invalidInput("This build has no matching SyncTeX map.")
        }
        let pdf = build.pdf, map = build.syncTeX
        let job = ((build.root as NSString).lastPathComponent as NSString).deletingPathExtension
        let scratch = try Scratch(files: [job + ".pdf": pdf, job + ".synctex.gz": map])
        defer { scratch.remove() }
        let environment = ToolEnvironment(configuration: configuration)
        let syncTeX = try environment.executable("synctex", configured: configuration.texBin?.appendingPathComponent("synctex"))
        let run = try await environment.run(
            syncTeX, arguments(try scratch.file(job + ".pdf").path),
            at: scratch.root, limits: .init(timeout: 5)
        )
        switch run.outcome {
        case .exited(0): break
        case .cancelled: throw CancellationError()
        case .exited(1) where run.standardError.contains("No tag"): return []
        default:
            throw EngineError.launch("SyncTeX lookup ended with \(run.outcome). \(run.standardError)")
        }
        return parseSyncTeX(run.standardOutput)
    }
}

// Shell escape handles TeX commands. Seatbelt additionally confines file contents and network access.
private let texSandboxProfile = #"""
(version 1)
(allow default)
(deny network*)
(deny file-read-data (vnode-type REGULAR-FILE))
(deny file-write*)
(allow file-read-data file-map-executable
 (literal "/")
 (subpath "/usr/bin") (subpath "/usr/lib") (subpath "/usr/libexec") (subpath "/usr/share")
 (subpath "/bin") (subpath "/System/Library") (subpath "/System/Cryptexes")
 (subpath "/System/Volumes/Preboot/Cryptexes")
 (subpath "/Library/Apple") (subpath "/Library/Fonts")
 (literal "/dev/null") (literal "/dev/urandom") (subpath "/dev/fd")
 (subpath (param "TEXROOT")) (subpath (param "SOURCE")) (subpath (param "OUTPUT")))
(allow file-write*
 (literal "/dev/null") (subpath (param "OUTPUT")))
"""#

private func parseSyncTeX(_ text: String) -> [[String: String]] {
    var inside = false
    var record: [String: String] = [:]
    var records: [[String: String]] = []
    for line in text.split(separator: "\n") {
        if line == "SyncTeX result begin" { inside = true; continue }
        if line == "SyncTeX result end" { break }
        guard inside, let colon = line.firstIndex(of: ":") else { continue }
        let key = String(line[..<colon])
        if (key == "Page" || key == "Input"), record[key] != nil {
            records.append(record)
            record = [:]
        }
        record[key] = String(line[line.index(after: colon)...])
    }
    if !record.isEmpty { records.append(record) }
    return records
}

private func projectPath(_ input: String, project: URL, directory: URL, paths: Set<String>) -> String? {
    let absolute = input.hasPrefix("/") ? input : directory.path + "/" + input
    let normalized = lexicalTeXPath(absolute)
    let base = lexicalTeXPath(project.path)
    guard normalized.hasPrefix(base + "/") else { return nil }
    let relative = String(normalized.dropFirst(base.count + 1))
    return paths.contains(relative) ? relative : nil
}

private func lexicalTeXPath(_ path: String) -> String {
    var parts: [Substring] = []
    for part in path.split(separator: "/") {
        if part == "." { continue }
        if part == ".." {
            if !parts.isEmpty { parts.removeLast() }
        } else {
            parts.append(part)
        }
    }
    let normalized = "/" + parts.joined(separator: "/")
    return normalized.hasPrefix("/var/") ? "/private" + normalized : normalized
}

private func parseTeXDiagnostics(
    _ text: String, project: URL, directory: URL, root: String, paths: Set<String>
) -> [EngineDiagnostic] {
    let fileLine = try! NSRegularExpression(pattern: #"^(.+?):(\d+):\s*(.+)"#)
    let warningLine = try! NSRegularExpression(pattern: #"on input line (\d+)"#)
    var diagnostics: [EngineDiagnostic] = []

    func add(_ diagnostic: EngineDiagnostic) {
        if diagnostics.count < 100, !diagnostics.contains(diagnostic) { diagnostics.append(diagnostic) }
    }

    for value in text.split(whereSeparator: \.isNewline) {
        let line = String(value).trimmingCharacters(in: .whitespaces)
        let range = NSRange(line.startIndex..., in: line)
        if let match = fileLine.firstMatch(in: line, range: range),
           let pathRange = Range(match.range(at: 1), in: line),
           let numberRange = Range(match.range(at: 2), in: line),
           let messageRange = Range(match.range(at: 3), in: line),
           let lineNumber = Int(line[numberRange]) {
            let file = String(line[pathRange])
            let location = projectPath(file, project: project, directory: directory, paths: paths)
                .map { SourceLocation(path: $0, line: lineNumber) }
            let message = String(line[messageRange])
            add(.init(message.contains("Warning") ? .warning : .error, message, location: location))
        } else if line.hasPrefix("! ") {
            add(.init(.error, String(line.dropFirst(2))))
        } else if line.hasPrefix("LaTeX Warning:") || line.hasPrefix("Package ") && line.contains(" Warning:") {
            let match = warningLine.firstMatch(in: line, range: range)
            let location = match.flatMap { Range($0.range(at: 1), in: line) }
                .flatMap { Int(line[$0]) }.map { SourceLocation(path: root, line: $0) }
            add(.init(.warning, line, location: location))
        }
    }
    return diagnostics
}

private func recommendTeXRepairs(_ diagnostics: [EngineDiagnostic], files: [String: Data]) -> [TeXRepair] {
    let typos = [
        #"\begn"#: #"\begin"#, #"\incldue"#: #"\include"#, #"\documetclass"#: #"\documentclass"#,
        #"\subsecton"#: #"\subsection"#, #"\secton"#: #"\section"#, #"\lable"#: #"\label"#,
        #"\textbff"#: #"\textbf"#, #"\fraq"#: #"\frac"#, #"\itm"#: #"\item"#,
    ]
    let commands = try! NSRegularExpression(pattern: #"\\[A-Za-z]+"#)
    var repairs: [TeXRepair] = []
    for diagnostic in diagnostics.prefix(30) {
        let message = diagnostic.message
        let location = diagnostic.location
        var repair: TeXRepair?
        if message.contains("Undefined control sequence") {
            repair = TeXRepair(summary: "Check the command spelling or its required package.", location: location, edit: nil)
            if let location, let data = files[location.path], data.count <= 2 * 1024 * 1024,
               let source = String(data: data, encoding: .utf8) {
                let lines = source.components(separatedBy: "\n")
                if lines.indices.contains(location.line - 1) {
                    let original = lines[location.line - 1]
                    let matches = commands.matches(in: original, range: NSRange(original.startIndex..., in: original))
                        .compactMap { Range($0.range, in: original) }
                        .filter { typos[String(original[$0])] != nil }
                    if matches.count == 1, let range = matches.first, let replacement = typos[String(original[range])],
                       !original[..<range.lowerBound].contains("%") {
                        let command = String(original[range])
                        let updated = original.replacingCharacters(in: range, with: replacement)
                        repair = TeXRepair(summary: "Change \(command) to \(replacement).", location: location,
                                           edit: .init(location: location, original: original, replacement: updated))
                    }
                }
            }
        } else if message.contains("Missing $ inserted") {
            repair = .init(summary: "Check that math symbols are inside matching math delimiters.", location: location, edit: nil)
        } else if message.contains("Runaway argument") || message.contains("File ended while scanning") || message.contains("Extra }") {
            repair = .init(summary: "Check the surrounding braces and command arguments.", location: location, edit: nil)
        } else if message.contains("ended by") {
            repair = .init(summary: "Match the names in the opening and closing environment commands.", location: location, edit: nil)
        } else if message.contains("not found") && (message.contains(".sty") || message.contains(".cls")) {
            repair = .init(summary: "Install the missing LaTeX package or class, then rebuild.", location: location, edit: nil)
        } else if message.contains("not found") {
            repair = .init(summary: "Check the referenced file path against the captured project.", location: location, edit: nil)
        }
        if let repair, !repairs.contains(repair) { repairs.append(repair) }
        if repairs.count == 8 { break }
    }
    return repairs
}
