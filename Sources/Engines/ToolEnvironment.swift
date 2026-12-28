import Foundation

struct ToolEnvironment: Sendable {
    let searchDirectories: [URL]
    let variables: [String: String]

    init(configuration: EngineConfiguration, primary: URL? = nil) {
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let defaults = ["/Library/TeX/texbin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
        let user = [".local/bin", ".elan/bin"].map { home.appendingPathComponent($0, isDirectory: true) }
        var seen: Set<String> = []
        searchDirectories = ([primary, configuration.texBin].compactMap { $0 } + configuration.extraSearchDirectories + defaults + user)
            .filter { $0.isFileURL && $0.path.hasPrefix("/") && !$0.path.contains(":") && seen.insert($0.path).inserted }

        // Supply a stable lookup path even when launched from Finder. Do not inherit shell overrides or credentials.
        var env = [
            "PATH": searchDirectories.map(\.path).joined(separator: ":"),
            "HOME": home.path,
            "LANG": "en_US.UTF-8",
            "LC_ALL": "en_US.UTF-8",
            "TMPDIR": FileManager.default.temporaryDirectory.path,
        ]
        if let lake = configuration.lake, lake.isFileURL {
            let bin = lake.deletingLastPathComponent()
            let toolHome = bin.deletingLastPathComponent()
            if bin.lastPathComponent == "bin", FileManager.default.fileExists(atPath: toolHome.appendingPathComponent("toolchains").path) {
                env["ELAN_HOME"] = toolHome.path
            }
        }
        variables = env
    }

    func executable(_ name: String, configured: URL? = nil) throws -> URL {
        if let configured {
            guard configured.isFileURL, configured.path.hasPrefix("/"),
                  FileManager.default.isExecutableFile(atPath: configured.path) else {
                throw EngineError.unavailable("The configured \(name) executable is unavailable at \(configured.path).")
            }
            return configured
        }
        for directory in searchDirectories {
            let candidate = directory.appendingPathComponent(name, isDirectory: false)
            if FileManager.default.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        throw EngineError.unavailable("Could not find \(name). Install it or configure its executable location.")
    }
}
