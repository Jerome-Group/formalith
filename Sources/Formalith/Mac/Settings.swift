import Foundation
import Engines
import Providers

enum Device {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let support = home.appendingPathComponent("Library/Application Support/Formalith", isDirectory: true)
    static let cache = home.appendingPathComponent("Library/Caches/org.jeromegroup.Formalith", isDirectory: true)
    static var tools: URL { support.appendingPathComponent("Tools", isDirectory: true).resolvingSymlinksInPath() }
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0-dev"
    static let build = Bundle.main.object(forInfoDictionaryKey: "FormalithRevision") as? String ?? "development"

    static func option(_ name: String) -> String? { UserDefaults.standard.string(forKey: name)?.nonempty }
    static func path(_ option: String, _ fallback: URL) -> URL {
        guard let string = Self.option(option) else { return fallback }
        return URL(fileURLWithPath: (string as NSString).expandingTildeInPath)
    }

    static func executable(_ name: String, preferred: [URL] = []) -> URL? {
        if let value = option("tool.\(name)") {
            return URL(fileURLWithPath: (value as NSString).expandingTildeInPath)
        }
        let paths = ["/opt/homebrew/bin", "/usr/local/bin", "/Library/TeX/texbin",
                     home.path + "/.local/bin", home.path + "/.elan/bin", "/usr/bin"]
        let candidates = preferred + paths.map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    static var search: URL? {
        let sibling = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("formalith-search")
        return executable("formalith-search", preferred: [sibling].compactMap { $0 })
    }

    static var tex: URL? {
        executable("latexmk", preferred: [
            tools.appendingPathComponent("TinyTeX/bin/universal-darwin/latexmk"),
            home.appendingPathComponent("Library/TinyTeX/bin/universal-darwin/latexmk"),
            URL(fileURLWithPath: "/Library/TeX/texbin/latexmk")
        ])?.deletingLastPathComponent().resolvingSymlinksInPath()
    }

    static var codex: URL? { executable("codex", preferred: [URL(fileURLWithPath: "/opt/homebrew/bin/codex")]) }
    static var leanProject: URL { path("tool.leanProject", tools.appendingPathComponent("Lean")) }
    static var configuration: EngineConfiguration {
        EngineConfiguration(python: executable("python3", preferred: [tools.appendingPathComponent("Python/bin/python")]),
                            texBin: tex, sage: executable("sage", preferred: [tools.appendingPathComponent("Sage/bin/sage")]),
                            lake: executable("lake", preferred: [tools.appendingPathComponent("elan/bin/lake")]))
    }
    static var canTypeset: Bool {
        guard let tex else { return false }
        return FileManager.default.isExecutableFile(atPath: tex.appendingPathComponent("latexmk").path)
    }
    static var engines: Engines { Engines(configuration: configuration) }

    static var installed: [String: String] {
        let settings = configuration
        let candidates: [String: URL?] = [
            "python3": settings.python, "sage": settings.sage, "lake": settings.lake, "codex": codex,
            "latexmk": tex?.appendingPathComponent("latexmk"), "synctex": tex?.appendingPathComponent("synctex"),
            "formalith-search": search
        ]
        return candidates.mapValues {
            guard let url = $0, FileManager.default.isExecutableFile(atPath: url.path) else { return "Unavailable" }
            return url.path
        }
    }

    static var assets: URL {
        if let folder = Bundle.main.resourceURL, FileManager.default.fileExists(atPath: folder.appendingPathComponent("Math/index.html").path) {
            return folder
        }
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/Resources")
    }
}

struct AgentOptions: Sendable {
    enum Access: String, CaseIterable { case scoped = "Scoped", full = "Full access" }
    var access: Access = .scoped
    var model: String?
    var effort: String?
    var literature = false
    var reviewChanges = false
    var reviewDrafts = false
    var route: ProviderRoute = .codexChatGPT
    var instructions = ""
    var suggestionsModel: String?
    var suggestionEffort: String?
    var profile = MathProfile.balanced
    var explicitRequest = false
    var refineDirections = false

    static var defaultAccess: Access {
        Device.option("agent.access").flatMap(Access.init(rawValue:)) ?? .full
    }

    static func load() -> AgentOptions {
        let defaults = UserDefaults.standard
        var options = AgentOptions(access: defaultAccess)
        options.profile = .read(defaults)
        let directions = defaults.object(forKey: "learning.directions") as? Bool ?? true
        let draft = defaults.object(forKey: "composer.local") as? Bool ?? true
        options.refineDirections = defaults.bool(forKey: "learning.refine") && (directions || draft)
        options.model = Device.option("agent.model")
        options.effort = Device.option("agent.effort")
        options.reviewChanges = defaults.bool(forKey: "agent.review")
        options.reviewDrafts = defaults.bool(forKey: "agent.drafts")
        options.instructions = Device.option("agent.instructions") ?? ""
        options.suggestionsModel = Device.option("agent.suggestions") ?? MathProfile.routine.model
        options.suggestionEffort = (defaults.string(forKey: "agent.suggestionEffort") ?? "low").nonempty
        if defaults.bool(forKey: "agent.useAPI") {
            let configured = Device.option("agent.endpoint") ?? "https://api.openai.com/v1"
            let endpoint = URL(string: configured) ?? URL(fileURLWithPath: "/invalid-endpoint")
            options.route = .openAICompatible(OpenAIEndpoint(baseURL: endpoint))
            options.model = Device.option("agent.apiModel")
            options.suggestionsModel = Device.option("agent.apiSuggestions")
            options.suggestionEffort = nil
            options.effort = nil
        }
        return options
    }
}
