import Foundation

public enum ManagedTool: String, CaseIterable, Sendable {
    case python, tex, lean, sage, all

    public func install(using installer: URL, onProgress: @escaping @Sendable (String) -> Void) async throws -> ToolRun {
        guard installer.isFileURL, installer.lastPathComponent == "install-tools",
              FileManager.default.isExecutableFile(atPath: installer.path) else {
            throw EngineError.unavailable("The tool installer is missing from this app.")
        }
        let environment = ToolEnvironment(configuration: EngineConfiguration())
        return try await environment.run(installer, [rawValue], at: FileManager.default.homeDirectoryForCurrentUser,
                                         limits: .init(timeout: 7200, maximumOutputBytes: 16 * 1024 * 1024),
                                         exchange: InstallationProgress(onProgress))
    }
}

private final class InstallationProgress: ToolExchange, @unchecked Sendable {
    let inputClosed = true
    private let update: @Sendable (String) -> Void
    private var last = Date.distantPast
    init(_ update: @escaping @Sendable (String) -> Void) { self.update = update }
    func takeInput() -> Data { Data() }
    func receive(_ bytes: Data) {
        let now = Date()
        if now.timeIntervalSince(last) > 0.3,
           let line = String(decoding: bytes, as: UTF8.self).split(whereSeparator: \.isNewline).last {
            last = now
            update(String(line.prefix(200)))
        }
    }
}
