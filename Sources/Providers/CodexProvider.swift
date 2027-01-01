#if os(macOS)
import Darwin
import CryptoKit
import Foundation

extension ProviderClient {
    func withCodex<T>(_ run: @escaping @Sendable (CodexWire) async throws -> T) async throws -> T {
        let wire = try CodexWire(executable: codexExecutable, authFile: codexAuthFile)
        defer { wire.close() }
        return try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: T.self) { group in
                group.addTask {
                    try await wire.initialize()
                    return try await run(wire)
                }
                group.addTask {
                    try await Task.sleep(for: .seconds(600))
                    wire.interrupt()
                    throw ProviderError.timedOut
                }
                defer { group.cancelAll() }
                guard let result = try await group.next() else { throw CancellationError() }
                return result
            }
        } onCancel: {
            wire.interrupt()
        }
    }
}

final class CodexWire: @unchecked Sendable {
    private enum RPC {
        case waiting
        case result(ProviderJSON)
    }

    private let process: Process
    private let stopped = DispatchSemaphore(value: 0)
    private let directory: URL
    private let workspace: URL
    private let input: FileHandle
    private var lines: AsyncLineSequence<FileHandle.AsyncBytes>.AsyncIterator
    private var nextID: Int64 = 0
    private var clientVersion: String?
    private var accountLabel: String?
    private static let deviceSalt: String = {
        let key = "provider.accountSalt"
        if let stored = UserDefaults.standard.string(forKey: key) { return stored }
        let salt = UUID().uuidString
        UserDefaults.standard.set(salt, forKey: key)
        return salt
    }()

    init(executable: URL?, authFile: URL?) throws {
        let machine = FileManager.default
        let accountFile = authFile ?? machine.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/auth.json")
        guard accountFile.isFileURL, machine.fileExists(atPath: accountFile.path) else {
            throw ProviderError.chatGPTLoginRequired
        }
        let candidates = [
            "/opt/homebrew/bin/codex", "/usr/local/bin/codex",
            machine.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/codex").path,
            "/Applications/Codex.app/Contents/Resources/codex"
        ]
        guard let selected = executable ?? candidates.first(where: {
            machine.isExecutableFile(atPath: $0)
        }).map({ URL(fileURLWithPath: $0) }),
              selected.isFileURL, machine.isExecutableFile(atPath: selected.path)
        else { throw ProviderError.missingCodex }

        guard let temporaryPath = realpath(machine.temporaryDirectory.path, nil) else {
            throw ProviderError.transport("Could not resolve the temporary directory for Codex.")
        }
        defer { free(temporaryPath) }
        directory = URL(fileURLWithPath: String(cString: temporaryPath), isDirectory: true)
            .appendingPathComponent("formalith-provider-\(UUID().uuidString)", isDirectory: true)
        workspace = directory.appendingPathComponent("workspace", isDirectory: true)
        let isolatedHome = directory.appendingPathComponent("home", isDirectory: true)
        let cliHome = directory.appendingPathComponent("codex", isDirectory: true)
        let toChild = Pipe()
        let fromChild = Pipe()
        input = toChild.fileHandleForWriting
        lines = fromChild.fileHandleForReading.bytes.lines.makeAsyncIterator()
        process = Process()

        do {
            try machine.createDirectory(at: directory, withIntermediateDirectories: false,
                                        attributes: [.posixPermissions: 0o700])
            for path in [workspace, isolatedHome, cliHome] {
                try machine.createDirectory(at: path, withIntermediateDirectories: false)
            }
            try machine.createSymbolicLink(at: cliHome.appendingPathComponent("auth.json"),
                                           withDestinationURL: accountFile)
            let config = """
                cli_auth_credentials_store = "file"
                web_search = "disabled"
                [features]
                apps = false
                plugins = false
                remote_plugin = false
                memories = false
                hooks = false
                shell_tool = false
                view_image = false
                """
            try config.write(to: cliHome.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)

            let binary = selected.resolvingSymlinksInPath().path
            // App Server needs network access for account transport. The isolated thread has
            // no native tools. The OS additionally confines writes and rejects other executables.
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
            process.arguments = [
                "-D", "SCRATCH=\(directory.path)", "-D", "CODEX=\(binary)", "-p",
                """
                (version 1)
                (allow default)
                (deny file-write* (require-not (subpath (param "SCRATCH"))))
                (deny process-exec (require-not (literal (param "CODEX"))))
                """,
                binary, "app-server", "--forced-login-method", "chatgpt", "--strict-config", "--stdio"
            ]
            process.environment = [
                "HOME": isolatedHome.path, "CODEX_HOME": cliHome.path,
                "TMPDIR": directory.path, "PATH": "/usr/bin:/bin"
            ]
            process.currentDirectoryURL = workspace
            process.standardInput = toChild
            process.standardOutput = fromChild
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { [stopped] _ in stopped.signal() }
            _ = fcntl(input.fileDescriptor, F_SETNOSIGPIPE, 1)
            try process.run()
        } catch {
            try? machine.removeItem(at: directory)
            throw ProviderError.transport("Could not start the isolated Codex App Server.")
        }
    }

    func interrupt() {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        process.terminate()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .milliseconds(600)) { [process] in
            guard process.isRunning else { return }
            var child = proc_bsdinfo()
            let size = MemoryLayout<proc_bsdinfo>.size
            guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &child, Int32(size)) == size,
                  child.pbi_ppid == UInt32(getpid()) else { return }
            _ = kill(pid, SIGKILL)
        }
    }

    func close() {
        try? input.close()
        interrupt()
        _ = stopped.wait(timeout: .now() + 1)
        try? FileManager.default.removeItem(at: directory)
    }

    func initialize() async throws {
        let initResponse = try await request("initialize", .object([
            "clientInfo": .object(["name": .string("formalith"), "version": .string("0.1.0")]),
            "capabilities": .object(["experimentalApi": .bool(true)])
        ]))
        guard let agent = initResponse["userAgent"].string,
              let version = agent.split(separator: " ").first?.split(separator: "/").last,
              let supported = version.range(of: "^[0-9]+\\.[0-9]+\\.[0-9]+$", options: .regularExpression),
              version[supported].split(separator: ".").compactMap({ Int($0) })
                .lexicographicallyPrecedes([0, 180, 0]) == false
        else { throw ProviderError.unsupportedCodex }
        try send(.object(["method": .string("initialized")]))
        clientVersion = String(version)
        let account = try await request("account/read", .object(["refreshToken": .bool(false)]))
        guard account["account"]["type"].string == "chatgpt" else {
            throw ProviderError.chatGPTLoginRequired
        }
        if let email = account["account"]["email"].string, !email.isEmpty {
            let stamp = SHA256.hash(data: Data((Self.deviceSalt + email.lowercased()).utf8))
            accountLabel = stamp.prefix(6).map { String(format: "%02x", $0) }.joined()
        }
    }

    func limits() async throws -> ProviderJSON {
        try await request("account/rateLimits/read", .object([:]))
    }

    func models() async throws -> [ProviderModel] {
        var entries: [ProviderModel] = []
        var cursor: String?
        var seenCursors: Set<String> = []
        repeat {
            var params: [String: ProviderJSON] = ["limit": .integer(100)]
            if let cursor { params["cursor"] = .string(cursor) }
            let response = try await request("model/list", .object(params))
            guard let data = response["data"].array else {
                throw ProviderError.protocolFailure("Codex did not return a model catalog.")
            }
            entries += data.compactMap { model in
                guard model["hidden"].bool != true, let id = model["model"].string else { return nil }
                return ProviderModel(
                    id: id, displayName: model["displayName"].string ?? id,
                    efforts: model["supportedReasoningEfforts"].array?.compactMap { $0["reasoningEffort"].string } ?? [],
                    defaultEffort: model["defaultReasoningEffort"].string,
                    supportsImages: model["inputModalities"].array.map { $0.contains(.string("image")) },
                    isDefault: model["isDefault"].bool == true
                )
            }
            cursor = response["nextCursor"].string
            if let cursor, !seenCursors.insert(cursor).inserted {
                throw ProviderError.protocolFailure("Codex returned a repeated model catalog cursor.")
            }
        } while cursor != nil
        return entries
    }

    func run(_ request: ProviderRequest, _ emitter: ProviderEmitter, handleTool: ProviderToolHandler?) async throws -> ProviderCompletion {
        let catalog = try await models()
        let selected = try ProviderChoice.codex(in: catalog, model: request.model, effort: request.effort)
        let choice = selected.model
        guard choice.supportsImages != false || !request.input.contains(where: {
                  if case .image = $0 { return true }
                  return false
              })
        else { throw ProviderError.modelRejected }
        let selectedEffort = selected.effort

        var threadSettings: [String: ProviderJSON] = [
            "model": .string(choice.id), "modelProvider": .string("openai"),
            "allowProviderModelFallback": .bool(false), "cwd": .string(workspace.path),
            "sandbox": .string("read-only"), "approvalPolicy": .string("never"),
            "ephemeral": .bool(true), "isolatedDynamicTools": .bool(true), "environments": .array([]),
            "baseInstructions": .string("You are the Formalith mathematics workbench assistant."),
            "developerInstructions": .string(request.instructions),
            "dynamicTools": .array(request.tools.map { tool in
                .object([
                    "type": .string("function"), "name": .string(tool.name),
                    "description": .string(tool.description), "inputSchema": tool.inputSchema
                ])
            })
        ]
        var config: [String: ProviderJSON] = [:]
        if let selectedEffort { config["model_reasoning_effort"] = .string(selectedEffort) }
        if let verbosity = request.verbosity { config["model_verbosity"] = .string(verbosity.rawValue) }
        if !config.isEmpty { threadSettings["config"] = .object(config) }
        let thread = try await self.request("thread/start", .object(threadSettings),
                                            evidence: (request, .codexThread, emitter))
        guard let threadID = thread["thread"]["id"].string,
              thread["model"].string == choice.id, thread["modelProvider"].string == "openai" else {
            throw ProviderError.protocolFailure("Codex did not report the selected ChatGPT model.")
        }

        guard thread["isolatedDynamicTools"].bool == true,
              thread["instructionSources"].array?.isEmpty == true,
              thread["approvalPolicy"].string == "never", thread["sandbox"]["type"].string == "readOnly",
              thread["reasoningEffort"].string == selectedEffort else {
            throw ProviderError.protocolFailure("Codex did not confirm isolated tools, read-only operation, and selected effort.")
        }

        var turnParams: [String: ProviderJSON] = [
            "threadId": .string(threadID), "model": .string(choice.id),
            "environments": .array([]), "clientUserMessageId": .string(request.id.uuidString),
            "sandboxPolicy": .object(["type": .string("readOnly"), "networkAccess": .bool(false)]),
            "effort": selectedEffort.map(ProviderJSON.string) ?? .null,
            "input": .array(request.input.map { item in
                switch item {
                case .text(let value): return .object(["type": .string("text"), "text": .string(value)])
                case .image(let value): return .object(["type": .string("image"), "url": .string(value.dataURL)])
                }
            })
        ]
        turnParams["outputSchema"] = request.outputSchema
        let turnRPC = try begin("turn/start", .object(turnParams), evidence: (request, .codexTurn, emitter))
        var execution: ProviderExecution?
        var meter = CodexMeter()
        var answer = CodexAnswer()
        var handledCalls: [String: ProviderToolResult] = [:]
        while true {
            let frame = try await read()
            let params = frame["params"]
            var observedTurnID: String?
            switch try result(frame, id: turnRPC) {
            case .result(let response):
                observedTurnID = response["turn"]["id"].string
                guard observedTurnID != nil else {
                    throw ProviderError.protocolFailure("Codex did not identify the turn.")
                }
            case .waiting:
                if params["threadId"].string == threadID {
                    observedTurnID = params["turnId"].string ?? params["turn"]["id"].string
                }
            }
            if execution == nil, let observedTurnID {
                let value = ProviderExecution(
                    requestID: request.id, route: request.route, model: choice.id, effort: selectedEffort,
                    sessionID: threadID, turnID: observedTurnID, accountLabel: accountLabel, clientVersion: clientVersion
                )
                execution = value
                emitter.yield(.started(value))
            }
            if let method = frame["method"].string, frame["id"] != .null, method != "item/tool/call" {
                try reject(frame)
                throw ProviderError.protocolFailure("Codex asked to use a capability outside the registered tools.")
            }
            guard let execution, params["threadId"].string == threadID,
                  observedTurnID != nil, observedTurnID == execution.turnID else { continue }

            switch frame["method"].string {
            case "thread/tokenUsage/updated":
                meter.receive(params["tokenUsage"], model: choice.id)
                emitter.yield(.usage(meter.slices))
            case "model/rerouted":
                throw ProviderError.modelRejected
            case "item/started":
                answer.started(params["item"])
            case "item/agentMessage/delta":
                if let delta = params["delta"].string, let id = params["itemId"].string,
                   let text = answer.delta(delta, id: id) {
                    emitter.yield(.textDelta(text))
                }
            case "item/completed":
                if let text = answer.completed(params["item"]) { emitter.yield(.textDelta(text)) }
            case "item/tool/call":
                guard let name = params["tool"].string, let callID = params["callId"].string,
                      params["namespace"] == .null, frame["id"] != .null else {
                    try reject(frame)
                    throw ProviderError.protocolFailure("Codex returned an invalid tool call.")
                }
                let call = ProviderToolCall(requestID: request.id, id: callID, name: name, arguments: params["arguments"])
                let result: ProviderToolResult
                if let previous = handledCalls[callID] {
                    result = previous
                } else {
                    result = try await respondToProviderTool(call, request: request, emitter: emitter, handler: handleTool)
                    handledCalls[callID] = result
                }
                let body: ProviderJSON = .object([
                    "id": frame["id"],
                    "result": .object([
                        "success": .bool(result.success),
                        "contentItems": .array([.object(["type": .string("inputText"), "text": .string(result.text)])])
                    ])
                ])
                try send(body, evidence: (request, .codexToolResult, emitter))
            case "turn/completed":
                switch params["turn"]["status"].string {
                case "completed":
                    let text = try answer.result()
                    return ProviderCompletion(execution: execution, text: text, finishReason: "completed", reportedTokens: meter.slices.reportedTotal)
                case "interrupted": throw CancellationError()
                default: throw CodexAnswer.failure(params["turn"]["error"])
                }
            default: continue
            }
        }
    }

    private typealias Evidence = (ProviderRequest, ProviderEvidence.Boundary, ProviderEmitter)

    private func send(_ frame: ProviderJSON, evidence: Evidence? = nil) throws {
        try Task.checkCancellation()
        let data = try encodeProviderJSON(frame)
        do {
            try input.write(contentsOf: data + [0x0a])
        } catch {
            throw ProviderError.transport("The Codex App Server connection closed.")
        }
        if let (request, boundary, emitter) = evidence {
            emitter.yield(.request(.init(requestID: request.id, route: request.route, boundary: boundary, payload: data)))
        }
    }

    private func begin(_ method: String, _ params: ProviderJSON, evidence: Evidence? = nil) throws -> Int64 {
        nextID += 1
        try send(.object(["id": .integer(nextID), "method": .string(method), "params": params]), evidence: evidence)
        return nextID
    }

    private func request(_ method: String, _ params: ProviderJSON, evidence: Evidence? = nil) async throws -> ProviderJSON {
        let id = try begin(method, params, evidence: evidence)
        while true {
            let frame = try await read()
            if case .result(let value) = try result(frame, id: id) { return value }
            if frame["id"] != .null, frame["method"] != .null {
                try reject(frame)
                throw ProviderError.protocolFailure("Codex asked to use a capability outside the registered tools.")
            }
        }
    }

    private func result(_ frame: ProviderJSON, id: Int64) throws -> RPC {
        guard frame["method"] == .null, frame["id"].integer == id else { return .waiting }
        if frame["error"] != .null {
            let code = frame["error"]["code"].integer ?? 0
            throw ProviderError.protocolFailure("Codex rejected the request (RPC \(code)). Check CLI compatibility and account access.")
        }
        return .result(frame["result"])
    }

    private func reject(_ frame: ProviderJSON) throws {
        try send(.object([
            "id": frame["id"],
            "error": .object(["code": .integer(-32601), "message": .string("Capability disabled by Formalith.")])
        ]))
    }

    private func read() async throws -> ProviderJSON {
        try Task.checkCancellation()
        do {
            guard let line = try await lines.next() else {
                try Task.checkCancellation()
                throw ProviderError.transport("Codex App Server closed before returning a result.")
            }
            return try decodeProviderJSON(Data(line.utf8))
        } catch let error as ProviderError {
            throw error
        } catch {
            try Task.checkCancellation()
            throw ProviderError.transport("Could not read the Codex App Server response.")
        }
    }
}
#endif
