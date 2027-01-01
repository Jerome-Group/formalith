import Foundation

public enum ProviderRoute: Codable, Equatable, Sendable {
    case codexChatGPT
    case openAICompatible(OpenAIEndpoint)
}

/// The base URL should include the version prefix when the server requires it, for example /v1.
/// Credentials are bound to this exact base URL in the device's Keychain.
public struct OpenAIEndpoint: Codable, Equatable, Sendable {
    public let baseURL: URL

    public init(baseURL: URL) {
        self.baseURL = baseURL
    }

    public static let openAI = Self(baseURL: URL(string: "https://api.openai.com/v1")!)

    func validatedKey() throws -> String {
        guard let components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.percentEncodedQuery == nil, components.percentEncodedFragment == nil
        else { throw ProviderError.invalidEndpoint }
        return baseURL.absoluteString
    }
}

public struct ProviderModel: Codable, Equatable, Sendable {
    public let id: String
    public let displayName: String
    public let efforts: [String]
    public let defaultEffort: String?
    public let supportsImages: Bool?
    public let isDefault: Bool
}

public enum ProviderInput: Codable, Equatable, Sendable {
    case text(String)
    case image(ProviderImage)
}

public struct ProviderImage: Codable, Equatable, Sendable {
    public enum Format: String, Codable, Sendable {
        case png, jpeg, webp
    }

    public let data: Data
    public let format: Format

    public init(data: Data, format: Format) {
        self.data = data
        self.format = format
    }

    var dataURL: String {
        "data:image/\(format.rawValue);base64,\(data.base64EncodedString())"
    }
}

public enum ProviderJSON: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case integer(Int64)
    case number(Double)
    case string(String)
    case array([Self])
    case object([String: Self])

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let flag = try? value.decode(Bool.self) { self = .bool(flag) }
        else if let integer = try? value.decode(Int64.self) { self = .integer(integer) }
        else if let number = try? value.decode(Double.self) { self = .number(number) }
        else if let string = try? value.decode(String.self) { self = .string(string) }
        else if let array = try? value.decode([Self].self) { self = .array(array) }
        else { self = .object(try value.decode([String: Self].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .integer(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    public subscript(key: String) -> Self {
        guard case .object(let value) = self else { return .null }
        return value[key] ?? .null
    }

    public var string: String? {
        guard case .string(let value) = self else { return nil }
        return value
    }

    public var array: [Self]? {
        guard case .array(let value) = self else { return nil }
        return value
    }

    public var integer: Int64? {
        guard case .integer(let value) = self else { return nil }
        return value
    }

    public var bool: Bool? {
        guard case .bool(let value) = self else { return nil }
        return value
    }
}

public struct ProviderTool: Codable, Equatable, Sendable {
    public let name: String
    public let description: String
    public let inputSchema: ProviderJSON

    public init(name: String, description: String, inputSchema: ProviderJSON) {
        self.name = name
        self.description = description
        self.inputSchema = inputSchema
    }
}

public struct ProviderToolCall: Codable, Equatable, Sendable {
    public let requestID: UUID
    public let id: String
    public let name: String
    public let arguments: ProviderJSON
}

public struct ProviderToolResult: Codable, Equatable, Sendable {
    public let text: String
    public let success: Bool

    public init(text: String, success: Bool = true) {
        self.text = text
        self.success = success
    }
}

public typealias ProviderToolHandler = @Sendable (ProviderToolCall) async throws -> ProviderToolResult

public struct ProviderRequest: Codable, Equatable, Sendable {
    public static let longestAnswerSeconds = 1_200

    var answerSeconds: Int {
        var sawImage = false
        for case .image in input {
            if sawImage { return Self.longestAnswerSeconds }
            sawImage = true
        }
        return 600
    }

    public let id: UUID
    public let route: ProviderRoute
    public let model: String?
    public let effort: String?
    public let instructions: String
    public let input: [ProviderInput]
    public let tools: [ProviderTool]
    public let outputSchema: ProviderJSON?

    public init(
        id: UUID = UUID(), route: ProviderRoute, model: String? = nil, effort: String? = nil,
        instructions: String = "", input: [ProviderInput], tools: [ProviderTool] = [], outputSchema: ProviderJSON? = nil
    ) {
        self.id = id
        self.route = route
        self.model = model
        self.effort = effort
        self.instructions = instructions
        self.input = input
        self.tools = tools
        self.outputSchema = outputSchema
    }

    func validate(handler: ProviderToolHandler?) throws {
        guard !input.isEmpty else { throw ProviderError.invalidRequest("Add a message or image.") }
        for item in input {
            if case .image(let image) = item, image.data.isEmpty || image.data.count > 10_000_000 {
                throw ProviderError.invalidRequest("Images must contain 1 byte to 10 MB.")
            }
        }
        if let outputSchema, route != .codexChatGPT || outputSchema["type"].string != "object" {
            throw ProviderError.invalidRequest("Structured replies require a Codex object schema.")
        }
        guard tools.isEmpty || handler != nil else {
            throw ProviderError.invalidRequest("Registered tools require a host handler.")
        }
        guard Set(tools.map(\.name)).count == tools.count,
              tools.allSatisfy({ $0.name.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression) != nil &&
                                $0.inputSchema["type"].string == "object" })
        else { throw ProviderError.invalidRequest("Use unique function names and object input schemas.") }
        guard (model.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? true),
              (effort.map { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? true)
        else { throw ProviderError.invalidRequest("Model and effort must be non-empty when selected.") }
    }
}

/// Exact JSON context transmitted to this adapter's transport. For Codex this is the local
/// app-server boundary. The provider can add its own internal context downstream.
public struct ProviderEvidence: Codable, Equatable, Sendable {
    public enum Boundary: String, Codable, Sendable {
        case codexThread, codexTurn, codexToolResult, apiChatCompletion
    }

    public let requestID: UUID
    public let route: ProviderRoute
    public let boundary: Boundary
    public let payload: Data
}

public struct ProviderExecution: Codable, Equatable, Sendable {
    public let requestID: UUID
    public let route: ProviderRoute
    public let model: String
    public let effort: String?
    public let sessionID: String?
    public let turnID: String?
    public internal(set) var accountLabel: String? = nil
    public internal(set) var clientVersion: String? = nil
}

public struct ProviderCompletion: Codable, Equatable, Sendable {
    public let execution: ProviderExecution
    public let text: String
    public let finishReason: String
    public var reportedTokens: Int64? = nil
}

public enum ProviderEvent: Equatable, Sendable {
    case request(ProviderEvidence)
    case started(ProviderExecution)
    case usage([TokenUsage])
    case textDelta(String)
    case toolCall(ProviderToolCall)
    case completed(ProviderCompletion)
}

public enum ProviderError: LocalizedError, Equatable, Sendable {
    case invalidRequest(String)
    case invalidEndpoint
    case missingCredential
    case keychainStatus(Int32)
    case unsupportedPlatform
    case missingCodex
    case unsupportedCodex
    case chatGPTLoginRequired
    case modelRejected
    case transport(String)
    case protocolFailure(String)
    case remoteStatus(Int)
    case timedOut

    public var errorDescription: String? {
        switch self {
        case .invalidRequest(let message), .transport(let message), .protocolFailure(let message):
            return message
        case .invalidEndpoint: return "Use an HTTPS API base URL without credentials, a query, or a fragment."
        case .missingCredential: return "Save an API key for this exact endpoint in Formalith."
        case .keychainStatus(let code): return "The device Keychain returned error \(code). Unlock it and try again."
        case .unsupportedPlatform: return "The installed Codex route runs on macOS."
        case .missingCodex: return "Install Codex CLI and select its executable in Formalith."
        case .unsupportedCodex: return "Update Codex CLI to version 0.180.0 or newer for isolated tool support."
        case .chatGPTLoginRequired: return "Sign in to Codex CLI with ChatGPT using its file-backed login."
        case .modelRejected: return "Choose an advertised model, supported effort, and compatible inputs."
        case .remoteStatus(let code): return "The API returned HTTP \(code). Check the endpoint, key, and account."
        case .timedOut: return "The provider timed out. Retry the request when ready."
        }
    }
}

typealias ProviderEmitter = AsyncThrowingStream<ProviderEvent, Error>.Continuation

public struct ProviderClient: Sendable {
    let codexExecutable: URL?
    let codexAuthFile: URL?
    let apiKeys: ProviderKeychain

    public init(codexExecutable: URL? = nil, codexAuthFile: URL? = nil, apiKeys: ProviderKeychain = .init()) {
        self.codexExecutable = codexExecutable
        self.codexAuthFile = codexAuthFile
        self.apiKeys = apiKeys
    }

    public func models(for route: ProviderRoute) async throws -> [ProviderModel] {
        switch route {
        case .codexChatGPT:
            #if os(macOS)
            return try await withCodex { wire in try await wire.models() }
            #else
            throw ProviderError.unsupportedPlatform
            #endif
        case .openAICompatible(let endpoint):
            return try await apiModels(endpoint)
        }
    }

    /// Cancel the consuming task to abort transport and cancel pending host callbacks.
    /// The host must revalidate authorization and cancellation before committing side effects.
    public func stream(_ request: ProviderRequest, handleTool: ProviderToolHandler? = nil)
        -> AsyncThrowingStream<ProviderEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try request.validate(handler: handleTool)
                    switch request.route {
                    case .codexChatGPT:
                        #if os(macOS)
                        let result = try await withCodex(timeout: .seconds(request.answerSeconds)) { wire in
                            try await wire.run(request, continuation, handleTool: handleTool)
                        }
                        try Task.checkCancellation()
                        continuation.yield(.completed(result))
                        #else
                        throw ProviderError.unsupportedPlatform
                        #endif
                    case .openAICompatible(let endpoint):
                        try await runAPI(request, endpoint, continuation, handleTool: handleTool)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

func encodeProviderJSON(_ value: ProviderJSON) throws -> Data {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return try encoder.encode(value)
}

func decodeProviderJSON(_ data: Data) throws -> ProviderJSON {
    do {
        return try JSONDecoder().decode(ProviderJSON.self, from: data)
    } catch {
        throw ProviderError.protocolFailure("The provider returned invalid JSON.")
    }
}

func respondToProviderTool(
    _ call: ProviderToolCall, request: ProviderRequest, emitter: ProviderEmitter,
    handler: ProviderToolHandler?
) async throws -> ProviderToolResult {
    try Task.checkCancellation()
    guard request.tools.contains(where: { $0.name == call.name }),
          case .object = call.arguments, let handler else {
        return .init(text: "Tool unavailable or arguments invalid.", success: false)
    }
    emitter.yield(.toolCall(call))
    do {
        let result = try await handler(call)
        try Task.checkCancellation()
        return result
    } catch is CancellationError {
        throw CancellationError()
    } catch {
        return .init(text: "Formalith could not complete the requested operation.", success: false)
    }
}
