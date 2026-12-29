import Foundation
import Providers
import Vault

extension Duration {
    var inSeconds: Double {
        let (seconds, attoseconds) = components
        return Double(seconds) + Double(attoseconds) / 1e18
    }
}

struct StandardRates {
    static let date = "2026-12-29"
    let input: Double
    let read: Double
    let output: Double

    init?(_ model: String) {
        switch model.replacing(#/-\d{4}-\d{2}-\d{2}$/#, with: "") {
        case "gpt-6.3-astra", "gpt-6.2-astra": (input, read, output) = (8, 0.4, 40)
        case "gpt-6.2-sol", "gpt-6.1-sol": (input, read, output) = (2, 0.1, 10)
        case "gpt-6.1-terra": (input, read, output) = (1, 0.05, 5)
        case "gpt-6-astra": (input, read, output) = (10, 1, 50)
        case "gpt-6-sol": (input, read, output) = (2, 0.2, 10)
        case "gpt-6-luna": (input, read, output) = (0.10, 0.01, 0.50)
        case "gpt-5.6-sol": (input, read, output) = (5, 0.5, 30)
        case "gpt-5.6-terra": (input, read, output) = (2, 0.2, 12)
        case "gpt-5.6-luna": (input, read, output) = (0.20, 0.02, 1.20)
        default: return nil
        }
    }

    func usd(_ row: TokenUsage) -> Double? {
        guard let total = row.count else { return nil }
        let reply = row.output ?? row.input.map { total - $0 } ?? 0
        let prompt = total - reply
        let reads = row.cached ?? 0, writes = row.writes ?? 0
        guard prompt >= reads + writes, reply >= row.reasoning ?? 0 else { return nil }
        let long = prompt > 272_000
        let regular = Double(prompt - reads - writes) * input
        let cached = Double(reads) * read + Double(writes) * input * 1.25
        return ((regular + cached) * (long ? 2 : 1) + Double(reply) * output * (long ? 1.5 : 1)) / 1_000_000
    }
}

extension UsageEntry {
    init(request: ProviderRequest, purpose: Purpose, chat: UUID? = nil, goal: UUID? = nil, material: UUID? = nil) {
        self.init(id: request.id, purpose: purpose, route: request.route == .codexChatGPT ? .subscription : .api,
                  chat: chat, goal: goal, material: material)
    }

    mutating func observe(_ event: ProviderEvent) {
        switch event {
        case .started(let actual):
            model = actual.model
            effort = actual.effort
        case .usage(let updated): samples = updated
        case .toolCall: tools += 1
        default: break
        }
    }
}

struct UsageTotals: Codable {
    var requests = 0
    var rounds = 0
    var tools = 0
    var retries = 0
    var suggestions = 0
    var incomplete = 0
    var unpriced = 0
    var estimatedSplits = 0
    var combined = 0
    var input: Int64?
    var cached: Int64?
    var writes: Int64?
    var output: Int64?
    var reasoning: Int64?
    var total: Int64?
    var equivalentUSD: Double?

    init() {}
    init(_ entry: UsageEntry) { add(entry) }

    mutating func add(_ entry: UsageEntry) {
        requests += 1
        if (0...Int.max - tools).contains(entry.tools) { tools += entry.tools }
        if entry.purpose == .retry { retries += 1 }
        if entry.purpose == .insertion || entry.purpose == .prediction { suggestions += 1 }
        rounds += entry.samples.count
        if entry.status != Turn.Status.finished.rawValue && entry.status != Turn.Status.stale.rawValue { incomplete += 1 }
        if entry.samples.isEmpty { unpriced += 1 }
        for row in entry.samples {
            guard row.valid else { unpriced += 1; continue }
            input = sum(input, row.input)
            cached = sum(cached, row.cached)
            writes = sum(writes, row.writes)
            output = sum(output, row.output)
            reasoning = sum(reasoning, row.reasoning)
            total = sum(total, row.count)
            if row.input == nil || row.output == nil || row.cached == nil || row.writes == nil ||
                (row.input ?? 0) + (row.output ?? 0) != row.count { estimatedSplits += 1 }
            if row.combined { combined += 1 }
            if let price = StandardRates(row.model)?.usd(row) { equivalentUSD = (equivalentUSD ?? 0) + price }
            else { unpriced += 1 }
        }
    }

    private func sum(_ base: Int64?, _ new: Int64?) -> Int64? {
        guard let new else { return base }
        let (value, overflow) = (base ?? 0).addingReportingOverflow(new)
        return overflow ? nil : value
    }
}

struct UsageReport: Codable {
    struct Group: Codable, Identifiable {
        var id: UUID
        var kind: Kind
        var title: String
        var totals = UsageTotals()
        var requests = Set<UUID>()
    }
    var rateDate = StandardRates.date
    var estimate = "Standard API equivalent in USD. Assumes 30-minute writes, uncached input for missing splits and one request per combined total. Reasoning is part of output. Excludes unknown rates and unreported usage. Background suggestions are local to this device."
    var workspace = UsageTotals()
    var subscription = UsageTotals()
    var api = UsageTotals()
    var groups = [Group]()
    var entries = [UsageEntry]()

    init(state: LibraryState, local: [UsageEntry]) {
        var records: [UUID: UsageEntry] = [:]
        for entry in local { records[entry.id] = entry }
        for chat in state.all where chat.kind == .conversation {
            for turn in chat.record.content.conversation?.turns ?? [] {
                if var entry = turn.usage {
                    entry.chat = chat.id
                    records[entry.id] = entry
                } else if let total = turn.reportedTokens {
                    let parts = turn.provider.components(separatedBy: " · ")
                    let model = parts.dropFirst().first ?? ""
                    records[turn.id] = UsageEntry(id: turn.id, date: turn.date, purpose: .answer,
                        route: parts.first == "API" ? .api : .subscription, chat: chat.id, model: model,
                        samples: [TokenUsage(model: model, total: total, combined: true)], status: turn.status.rawValue)
                }
            }
        }
        entries = records.values.sorted { $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date > $1.date }
        var byID: [UUID: Group] = [:]
        for entry in entries {
            workspace.add(entry)
            if entry.route == .subscription { subscription.add(entry) } else { api.add(entry) }
            var groups = Set([entry.chat, entry.material, entry.goal].compactMap { $0 })
            var goals = Set([entry.goal].compactMap { $0 })
            var subjects = Set<UUID>()
            for id in groups {
                if let record = state.current[id]?.record {
                    goals.formUnion(record.goals)
                    subjects.formUnion(record.subjects)
                }
            }
            for goal in goals {
                for id in state.ancestry(goal) {
                    groups.insert(id)
                    subjects.formUnion(state.current[id]?.record.subjects ?? [])
                }
            }
            for id in subjects { groups.formUnion(state.ancestry(id)) }
            for id in groups {
                guard let item = state.current[id] else { continue }
                byID[id, default: Group(id: id, kind: item.kind, title: item.title)].totals.add(entry)
                byID[id]?.requests.insert(entry.id)
            }
        }
        groups = byID.values.sorted { $0.title == $1.title ? $0.id.uuidString < $1.id.uuidString : $0.title < $1.title }
    }
}

struct UsageJournal: Sendable {
    let folder: URL

    init(_ workspace: UUID, root: URL = Device.support) {
        folder = root.appendingPathComponent("Usage", isDirectory: true).appendingPathComponent(workspace.uuidString, isDirectory: true)
    }

    func save(_ entry: UsageEntry) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try Codec.encode(entry).write(to: folder.appendingPathComponent(entry.id.uuidString + ".json"), options: .atomic)
    }

    func read() throws -> [UsageEntry] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.map { try Codec.decode(UsageEntry.self, Data(contentsOf: $0)) }
    }
}
