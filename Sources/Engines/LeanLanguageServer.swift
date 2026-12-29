import Foundation

public struct LeanCompletion: Equatable, Sendable {
    public let label: String
    public let detail: String?
    public let insertText: String?
}

public struct LeanInspection: Sendable {
    /// An empty array represents a tactic with no remaining goals. Nil means no tactic goal was reported.
    public let goals: [String]?
    public let expectedType: String?
    public let completions: [LeanCompletion]
    public let diagnostics: [EngineDiagnostic]
    public let run: ToolRun
}

extension Engines {
    /// Uses one-based lines and one-based UTF-16 columns, matching macOS editor ranges.
    public func inspectLean(
        source: String,
        project: URL,
        line: Int,
        column: Int,
        path: String = "Main.lean",
        files: [String: Data] = [:],
        limits: RunLimits = .init(timeout: 135)
    ) async throws -> LeanInspection {
        try Scratch.validate(path)
        let lines = source.components(separatedBy: "\n")
        guard line > 0, line <= lines.count, column > 0, column <= lines[line - 1].utf16.count + 1 else {
            throw EngineError.invalidInput("Select a location inside the Lean source.")
        }
        let project = try LeanProject(project, configuration: configuration)
        let snapshot = try LeanSnapshot(source: source, path: path, files: files, limits: limits)
        defer { snapshot.scratch.remove() }
        let dependencies = try await snapshot.dependencies(in: project)
        if !dependencies.isEmpty {
            let build = try await snapshot.compile(dependencies, in: project, includeMain: false, audit: false)
            if !build.succeeded {
                var problems = leanDiagnostics(build, snapshot)
                problems += runDiagnostic(build, operation: "Building imports", existing: problems)
                return LeanInspection(goals: nil, expectedType: nil, completions: [], diagnostics: problems, run: build)
            }
        }
        let exchange = LeanLanguageExchange(
            directory: project.directory, document: try snapshot.scratch.file(LeanSnapshot.main), path: path,
            source: source, line: line - 1, column: column - 1
        )
        let run = try await snapshot.run(project, script: "exec lean --server", arguments: [], exchange: exchange)
        let diagnostics = exchange.diagnostics + runDiagnostic(run, operation: "Lean language server", existing: exchange.diagnostics)
        return LeanInspection(goals: exchange.goals, expectedType: exchange.expectedType,
                              completions: exchange.completions, diagnostics: diagnostics, run: run)
    }
}

private final class LeanLanguageExchange: ToolExchange, @unchecked Sendable {
    private let uri: String
    private let path: String
    private let source: String
    private let position: [String: Int]
    private var pending = Data()
    private var received = Data()
    private var awaiting: Set<Int> = [3, 4, 5]
    private var publishedDiagnostics: [EngineDiagnostic] = []

    private(set) var inputClosed = false
    private(set) var goals: [String]?
    private(set) var expectedType: String?
    private(set) var completions: [LeanCompletion] = []
    private(set) var problems: [EngineDiagnostic] = []

    var diagnostics: [EngineDiagnostic] { publishedDiagnostics + problems }

    init(directory: URL, document: URL, path: String, source: String, line: Int, column: Int) {
        self.uri = document.absoluteString
        self.path = path
        self.source = source
        self.position = ["line": line, "character": column]
        send("initialize", id: 1, params: [
            "processId": ProcessInfo.processInfo.processIdentifier,
            "rootUri": directory.absoluteString,
            "capabilities": ["general": ["positionEncodings": ["utf-16"]]],
            "initializationOptions": ["hasWidgets": false],
        ])
    }

    func takeInput() -> Data {
        defer { pending = Data() }
        return pending
    }

    func receive(_ bytes: Data) {
        received.append(bytes)
        let separator = Data("\r\n\r\n".utf8)
        while let headerEnd = received.range(of: separator) {
            let header = String(decoding: received[..<headerEnd.lowerBound], as: UTF8.self)
            let length = header.components(separatedBy: "\r\n").lazy.compactMap { line -> Int? in
                let parts = line.split(separator: ":", maxSplits: 1)
                guard parts.count == 2, parts[0].lowercased() == "content-length" else { return nil }
                return Int(parts[1].trimmingCharacters(in: .whitespaces))
            }.first
            guard let length, length > 0, length <= 64 * 1024 * 1024 else {
                problems.append(.init(.error, "Lean sent an invalid language server message."))
                received.removeAll()
                inputClosed = true
                return
            }
            guard received.endIndex - headerEnd.upperBound >= length else { return }
            let end = headerEnd.upperBound + length
            let body = received[headerEnd.upperBound..<end]
            received.removeSubrange(received.startIndex..<end)
            if let message = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
                handle(message)
            }
        }
    }

    private func handle(_ message: [String: Any]) {
        if let method = message["method"] as? String {
            if method == "textDocument/publishDiagnostics", let params = message["params"] as? [String: Any],
               params["uri"] as? String == uri, let diagnostics = params["diagnostics"] as? [[String: Any]] {
                let parsed = diagnostics.compactMap(readDiagnostic)
                if params["isIncremental"] as? Bool == true {
                    publishedDiagnostics.append(contentsOf: parsed)
                } else {
                    publishedDiagnostics = parsed
                }
            } else if let id = message["id"] {
                enqueue(["jsonrpc": "2.0", "id": id, "result": NSNull()])
            }
            return
        }
        guard let id = message["id"] as? Int else { return }
        if let error = message["error"] as? [String: Any], let text = error["message"] as? String {
            problems.append(.init(.warning, "Lean language server: \(text)"))
            if id == 1 {
                inputClosed = true
                return
            }
        }
        let result = message["result"]
        let document = ["uri": uri]
        let atPosition: [String: Any] = ["textDocument": document, "position": position]
        switch id {
        case 1:
            send("initialized", params: [:])
            send("textDocument/didOpen", params: [
                "textDocument": ["uri": uri, "languageId": "lean4", "version": 1, "text": source],
                "dependencyBuildMode": "never",
            ])
            send("textDocument/waitForDiagnostics", id: 2, params: ["uri": uri, "version": 1])
        case 2:
            send("$/lean/plainGoal", id: 3, params: atPosition)
            send("$/lean/plainTermGoal", id: 4, params: atPosition)
            send("textDocument/completion", id: 5, params: atPosition)
        case 3:
            goals = (result as? [String: Any])?["goals"] as? [String]
        case 4:
            expectedType = (result as? [String: Any])?["goal"] as? String
        case 5:
            let items = (result as? [String: Any])?["items"] as? [[String: Any]] ?? result as? [[String: Any]] ?? []
            completions = items.prefix(100).compactMap { item in
                guard let label = item["label"] as? String else { return nil }
                let edit = item["textEdit"] as? [String: Any]
                return LeanCompletion(label: label, detail: item["detail"] as? String,
                                      insertText: edit?["newText"] as? String ?? item["insertText"] as? String)
            }
        case 6:
            send("exit")
            inputClosed = true
        default: return
        }
        if awaiting.remove(id) != nil, awaiting.isEmpty {
            send("textDocument/didClose", params: ["textDocument": document])
            send("shutdown", id: 6)
        }
    }

    private func readDiagnostic(_ item: [String: Any]) -> EngineDiagnostic? {
        guard let message = item["message"] as? String else { return nil }
        let start = (item["range"] as? [String: Any])?["start"] as? [String: Int]
        let location = start?["line"].map { SourceLocation(path: path, line: $0 + 1, column: start?["character"].map { $0 + 1 }) }
        let severity: EngineDiagnostic.Severity
        switch item["severity"] as? Int {
        case 1: severity = .error
        case 2: severity = .warning
        default: severity = .information
        }
        return EngineDiagnostic(severity, message, location: location)
    }

    private func send(_ method: String, id: Int? = nil, params: [String: Any]? = nil) {
        var message: [String: Any] = ["jsonrpc": "2.0", "method": method]
        if let id { message["id"] = id }
        if let params { message["params"] = params }
        enqueue(message)
    }

    private func enqueue(_ message: [String: Any]) {
        guard let body = try? JSONSerialization.data(withJSONObject: message) else {
            problems.append(.init(.error, "Could not encode a Lean language server request."))
            inputClosed = true
            return
        }
        pending.append(Data("Content-Length: \(body.count)\r\n\r\n".utf8))
        pending.append(body)
    }
}
