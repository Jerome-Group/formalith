import Darwin
import Foundation

struct SearchHelper {
    let url: URL
    let cache: URL

    struct Response: Decodable {
        struct Hit: Decodable { let position: Int }
        var count: Int
        var generation: String
        var hits: [Hit]
    }

    enum Failure: LocalizedError {
        case syntax, cleanup
        var errorDescription: String? {
            switch self {
            case .syntax: "Check the query syntax or use an exact symbol search."
            case .cleanup: "The previous search has not stopped. Close it before retrying."
            }
        }
    }

    func execute(_ mode: String, generation: String, input: Data) throws -> Response {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let inputURL = directory.appendingPathComponent("batch")
        try input.write(to: inputURL)
        let handle = try FileHandle(forReadingFrom: inputURL)
        defer { try? handle.close() }
        let output = directory.appendingPathComponent("result")
        try Data().write(to: output)
        let destination = try FileHandle(forWritingTo: output)
        defer { try? destination.close() }
        let process = Process()
        process.executableURL = url
        process.arguments = [mode, cache.path, generation]
        process.standardInput = handle
        process.standardOutput = destination
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try Task.checkCancellation()
        try process.run()
        let timeout: DispatchTime = .now() + (mode == "index" ? 90 : 12)
        while finished.wait(timeout: .now() + .milliseconds(35)) == .timedOut {
            if !Task.isCancelled && DispatchTime.now() < timeout { continue }
            if process.isRunning { process.terminate() }
            if finished.wait(timeout: .now() + .milliseconds(600)) == .timedOut {
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                guard finished.wait(timeout: .now() + 2) == .success else { throw Failure.cleanup }
            }
            try Task.checkCancellation()
            throw Problem.message("Passage search timed out.")
        }
        try Task.checkCancellation()
        if process.terminationStatus == 64 { throw Failure.syntax }
        guard process.terminationStatus == 0 else { throw Problem.message("Passage search stopped unexpectedly.") }
        let data = try Data(contentsOf: output, options: .mappedIfSafe)
        guard data.count < 128 * 1024 else { throw Problem.message("Oversized search reply.") }
        let result = try Codec.decode(Response.self, data)
        guard result.generation == generation, result.hits.count <= 100, result.hits.allSatisfy({ $0.position >= 0 && $0.position < result.count }) else {
            throw Problem.message("The index returned a mismatched generation.")
        }
        return result
    }
}
