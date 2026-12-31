import Foundation

public struct ProviderCatalog: Codable, Equatable, Sendable {
    public let models: [ProviderModel]
    public let limits: [Window]
    public let observed: Date

    public struct Window: Codable, Equatable, Sendable {
        public var remainingPercent: Int
        public var minutes: Int?
        public var reset: Date?

        init?(_ value: ProviderJSON) {
            guard let used = value["usedPercent"].integer, used >= 0 else { return nil }
            remainingPercent = 100 - Int(min(used, 100))
            minutes = value["windowDurationMins"].integer.flatMap { $0 > 0 ? Int(exactly: $0) : nil }
            reset = value["resetsAt"].integer.flatMap { (1...253402300799).contains($0) ? Date(timeIntervalSince1970: Double($0)) : nil }
        }
    }

    init(models: [ProviderModel], limits: ProviderJSON = .null) {
        self.models = models
        let codex = limits["rateLimitsByLimitId"]["codex"]
        let bucket = codex == .null ? limits["rateLimits"] : codex
        self.limits = ["primary", "secondary"].compactMap { Window(bucket[$0]) }
        observed = Date()
    }
}

public struct ProviderChoice: Equatable, Sendable {
    public static let codexPreference = (model: "gpt-6.2-sol", effort: "medium")

    public let model: ProviderModel
    public let effort: String?

    public static func codex(in catalog: [ProviderModel], model: String?, effort: String?) throws -> Self {
        let preferred = catalog.first { $0.id == codexPreference.model && $0.efforts.contains(codexPreference.effort) }
        let inherited = preferred ?? catalog.first(where: \.isDefault)
        guard let choice = model.map({ id in catalog.first { $0.id == id } }) ?? inherited,
              effort.map({ choice.efforts.contains($0) }) ?? true else { throw ProviderError.modelRejected }
        let selected = effort ?? (model == nil && choice.id == preferred?.id ? codexPreference.effort : choice.defaultEffort)
        return Self(model: choice, effort: selected)
    }
}

public extension ProviderClient {
    func catalog(for route: ProviderRoute) async throws -> ProviderCatalog {
        #if os(macOS)
        if route == .codexChatGPT {
            return try await withCodex { wire in
                let models = try await wire.models()
                let limits = try? await wire.limits()
                try Task.checkCancellation()
                return ProviderCatalog(models: models, limits: limits ?? .null)
            }
        }
        #endif
        return ProviderCatalog(models: try await models(for: route))
    }
}
