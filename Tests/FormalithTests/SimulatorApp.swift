import Foundation
@testable import Formalith

struct SimulatorApp {
    private static let bundle = "org.formalith.Mobile"
    private let device: String
    let cache: URL

    init(_ device: String) throws {
        guard UUID(uuidString: device) != nil else { throw Problem.message("Use a booted simulator UUID.") }
        self.device = device
        let folder = try Self.run(["get_app_container", device, Self.bundle, "data"])
        guard folder.hasPrefix("/") else { throw Problem.message("Install the Debug app first.") }
        cache = URL(fileURLWithPath: folder).appendingPathComponent("Library/Caches", isDirectory: true)
    }

    private static func run(_ args: [String]) throws -> String {
        let run = Process()
        let pipe = Pipe()
        run.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        run.arguments = ["simctl"] + args
        run.standardOutput = pipe
        try run.run()
        let result = pipe.fileHandleForReading.readDataToEndOfFile()
        run.waitUntilExit()
        guard run.terminationStatus == 0 else { throw Problem.message("Couldn’t run the simulator check.") }
        return String(decoding: result, as: UTF8.self).trimmed
    }

    func launch(_ arguments: [String]) throws {
        _ = try Self.run(["launch", "--terminate-running-process", device, Self.bundle, "--formalith-demo"] + arguments)
    }

    func waitFor(_ file: URL, timeout: Duration = .seconds(35)) async throws -> Data {
        let limit = ContinuousClock.now + timeout
        while ContinuousClock.now < limit {
            if let bytes = try? Data(contentsOf: file) { return bytes }
            try await Task.sleep(for: .milliseconds(150))
        }
        throw Problem.message("No response from the simulator for \(file.lastPathComponent).")
    }
}
