import Foundation

public struct LeanCompletion: Equatable, Sendable {
    public let label: String
    public let detail: String?
    public let insertText: String?
}

public struct LeanFeedback: Sendable {
    /// An empty array represents a tactic with no remaining goals. Nil means no tactic goal was reported.
    public let goals: [String]?
    public let expectedType: String?
    public let completions: [LeanCompletion]
    public let diagnostics: [EngineDiagnostic]
}

public struct LeanInspection: Sendable {
    public let feedback: LeanFeedback
    public let run: ToolRun

    public var goals: [String]? { feedback.goals }
    public var expectedType: String? { feedback.expectedType }
    public var completions: [LeanCompletion] { feedback.completions }
    public var diagnostics: [EngineDiagnostic] { feedback.diagnostics }
}

/// A single worker serializes the protocol. New cursor positions supersede any waiting input.
public final class LeanEditor: @unchecked Sendable {
    fileprivate struct Update {
        var id: UUID
        var text: String
        var line: Int
        var column: Int
    }
    fileprivate enum Request { case inspect(Update), finish }
    fileprivate let initial: UUID
    fileprivate let emit: @Sendable (UUID, LeanFeedback) -> Void
    private let lock = NSLock()
    private var next: Request?

    public init(initial: UUID, receive: @escaping @Sendable (UUID, LeanFeedback) -> Void) {
        self.initial = initial
        emit = receive
    }

    public func update(id: UUID, text: String, line: Int, column: Int) {
        lock.withLock {
            if case .finish = next { return }
            next = .inspect(Update(id: id, text: text, line: line, column: column))
        }
    }

    public func finish() { lock.withLock { next = .finish } }

    fileprivate func take() -> Request? {
        lock.withLock {
            defer { next = nil }
            return next
        }
    }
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
        editor: LeanEditor? = nil,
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
                return LeanInspection(feedback: LeanFeedback(goals: nil, expectedType: nil, completions: [], diagnostics: problems), run: build)
            }
        }
        let initial = LeanLanguageExchange(
            directory: project.directory, document: try snapshot.scratch.file(LeanSnapshot.main), path: path,
            source: source, line: line - 1, column: column - 1, editor: editor
        )
        let command = try snapshot.command(project, script: "exec lean --server")
        let (run, exchange) = try await runTool(command, exchange: initial)
        let diagnostics = exchange.diagnostics + runDiagnostic(run, operation: "Lean language server", existing: exchange.diagnostics)
        return LeanInspection(feedback: LeanFeedback(goals: exchange.goals, expectedType: exchange.expectedType,
                                                     completions: exchange.completions, diagnostics: diagnostics), run: run)
    }
}

private struct LeanLanguageExchange: ToolExchange {
    private let uri: String
    private let path: String
    private var source: String
    private var position: [String: Int]
    private let editor: LeanEditor?
    private var ticket: UUID
    private var version = 1
    private var idle = false
    private var closing = false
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

    init(directory: URL, document: URL, path: String, source: String, line: Int, column: Int, editor: LeanEditor?) {
        self.editor = editor
        self.ticket = editor?.initial ?? UUID()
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

    private mutating func finish() {
        closing = true
        idle = false
        send("textDocument/didClose", params: ["textDocument": ["uri": uri]])
        send("shutdown", id: 6)
    }

    mutating func takeInput() -> Data {
        if idle, let next = editor?.take() {
            switch next {
            case .finish: finish()
            case .inspect(let change):
                idle = false
                ticket = change.id
                goals = nil
                expectedType = nil
                completions = []
                problems = []
                awaiting = [3, 4, 5]
                position = ["line": max(0, change.line - 1), "character": max(0, change.column - 1)]
                if source != change.text {
                    source = change.text
                    publishedDiagnostics = []
                    version += 1
                    send("textDocument/didChange", params: [
                        "textDocument": ["uri": uri, "version": version] as [String: Any],
                        "contentChanges": [["text": source]],
                    ])
                    send("textDocument/waitForDiagnostics", id: 2, params: ["uri": uri, "version": version])
                } else {
                    queryCursor()
                }
            }
        }
        defer { pending = Data() }
        return pending
    }

    mutating func receive(_ bytes: Data) {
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

    private mutating func queryCursor() {
        let atPosition: [String: Any] = ["textDocument": ["uri": uri], "position": position]
        send("$/lean/plainGoal", id: 3, params: atPosition)
        send("$/lean/plainTermGoal", id: 4, params: atPosition)
        send("textDocument/completion", id: 5, params: atPosition)
    }

    private mutating func handle(_ message: [String: Any]) {
        if let method = message["method"] as? String {
            if method == "textDocument/publishDiagnostics", !closing, let params = message["params"] as? [String: Any],
               (params["version"] as? Int ?? version) == version, params["uri"] as? String == uri, let diagnostics = params["diagnostics"] as? [[String: Any]] {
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
        switch id {
        case 1:
            send("initialized", params: [:])
            send("textDocument/didOpen", params: [
                "textDocument": ["uri": uri, "languageId": "lean4", "version": 1, "text": source],
                "dependencyBuildMode": "never",
            ])
            send("textDocument/waitForDiagnostics", id: 2, params: ["uri": uri, "version": 1])
        case 2: queryCursor()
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
            if let editor {
                idle = true
                editor.emit(ticket, LeanFeedback(goals: goals, expectedType: expectedType, completions: completions, diagnostics: diagnostics))
            } else {
                finish()
            }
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

    private mutating func send(_ method: String, id: Int? = nil, params: [String: Any]? = nil) {
        var message: [String: Any] = ["jsonrpc": "2.0", "method": method]
        if let id { message["id"] = id }
        if let params { message["params"] = params }
        enqueue(message)
    }

    private mutating func enqueue(_ message: [String: Any]) {
        guard let body = try? JSONSerialization.data(withJSONObject: message) else {
            problems.append(.init(.error, "Could not encode a Lean language server request."))
            inputClosed = true
            return
        }
        pending.append(Data("Content-Length: \(body.count)\r\n\r\n".utf8))
        pending.append(body)
    }
}
