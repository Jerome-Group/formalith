import Foundation

public struct EngineConfiguration: Sendable {
    public var python: URL?
    public var texBin: URL?
    public var sage: URL?
    public var lake: URL?
    public var extraSearchDirectories: [URL]

    public init(
        python: URL? = nil,
        texBin: URL? = nil,
        sage: URL? = nil,
        lake: URL? = nil,
        extraSearchDirectories: [URL] = []
    ) {
        self.python = python
        self.texBin = texBin
        self.sage = sage
        self.lake = lake
        self.extraSearchDirectories = extraSearchDirectories
    }
}

public struct RunLimits: Sendable {
    public let timeout: TimeInterval
    public let maximumOutputBytes: Int
    public let maximumArtifactBytes: Int

    public init(
        timeout: TimeInterval = 60,
        maximumOutputBytes: Int = 2 * 1024 * 1024,
        maximumArtifactBytes: Int = 32 * 1024 * 1024
    ) {
        self.timeout = timeout
        self.maximumOutputBytes = maximumOutputBytes
        self.maximumArtifactBytes = maximumArtifactBytes
    }
}

public enum RunOutcome: Equatable, Sendable {
    case exited(Int32)
    case signaled(Int32)
    case timedOut
    case cancelled
    case outputLimit
}

public struct ToolRun: Sendable {
    public let executable: URL
    public let arguments: [String]
    public let workingDirectory: URL
    public let effectivePATH: String
    public let startedAt: Date
    public let finishedAt: Date
    public let outcome: RunOutcome
    public let stdout: Data
    public let stderr: Data

    public var succeeded: Bool { outcome == .exited(0) }
    public var standardOutput: String { String(decoding: stdout, as: UTF8.self) }
    public var standardError: String { String(decoding: stderr, as: UTF8.self) }
}

public struct SourceLocation: Codable, Equatable, Sendable {
    public let path: String
    /// One-based source line.
    public let line: Int
    /// One-based source column in the originating tool's coordinate system.
    public let column: Int?

    public init(path: String, line: Int, column: Int? = nil) {
        self.path = path
        self.line = line
        self.column = column
    }
}

public struct EngineDiagnostic: Codable, Equatable, Sendable {
    public enum Severity: String, Codable, Sendable {
        case error, warning, information
    }

    public let severity: Severity
    public let message: String
    public let location: SourceLocation?

    public init(_ severity: Severity, _ message: String, location: SourceLocation? = nil) {
        self.severity = severity
        self.message = message
        self.location = location
    }
}

public enum EngineError: LocalizedError, Sendable {
    case unavailable(String)
    case invalidInput(String)
    case launch(String)
    case unsupportedPlatform

    public var errorDescription: String? {
        switch self {
        case let .unavailable(message), let .invalidInput(message), let .launch(message): message
        case .unsupportedPlatform: "This tool runs on macOS."
        }
    }
}

/// Runs tools against captured inputs. Explicitly executed scripts, notebooks and Lean source run with the account's permissions.
public struct Engines: Sendable {
    public let configuration: EngineConfiguration

    public init(configuration: EngineConfiguration = .init()) {
        self.configuration = configuration
    }
}

func runDiagnostic(_ run: ToolRun, operation: String, existing: [EngineDiagnostic] = []) -> [EngineDiagnostic] {
    switch run.outcome {
    case .exited(0): return []
    case .cancelled: return [.init(.information, "\(operation) was cancelled.")]
    case .timedOut: return [.init(.error, "\(operation) exceeded its time limit.")]
    case .outputLimit: return [.init(.error, "\(operation) exceeded its output limit.")]
    case let .signaled(signal): return [.init(.error, "\(operation) ended on signal \(signal).")]
    case let .exited(status):
        if existing.contains(where: { $0.severity == .error }) { return [] }
        let detail = run.standardError.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = detail.isEmpty ? "\(operation) exited with status \(status)." : String(detail.prefix(8_192))
        return [.init(.error, message)]
    }
}
