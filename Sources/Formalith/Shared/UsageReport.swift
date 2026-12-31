import Foundation
#if os(macOS)
import Providers
#endif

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

extension Turn {
    var responseTotals: UsageTotals {
        var result = UsageTotals()
        if let primary = recordedUsage {
            result.add(primary)
            if let helper = suggestionUsage, helper.assisting == primary.id, helper.id != primary.id, helper.purpose == .prediction {
                result.add(helper)
            }
        }
        return result
    }

    var recordedUsage: UsageEntry? {
        if let usage, !usage.samples.isEmpty || reportedTokens == nil { return usage }
        guard let total = reportedTokens else { return nil }
        let parts = provider.components(separatedBy: " · ")
        let model = usage?.model ?? parts.dropFirst().first ?? ""
        var entry = usage ?? UsageEntry(id: id, date: date, purpose: .answer,
            route: parts.first == "API" ? .api : .subscription, chat: chatID, model: model, status: status.rawValue)
        entry.samples = [TokenUsage(model: model, total: total, combined: true)]
        return entry
    }
}

struct UsageTotals: Codable, Sendable {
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

    var priceAmount: String {
        guard let amount = equivalentUSD else { return "Price unavailable" }
        if amount > 0, amount < 0.01 { return "< US$0.01" }
        let price = amount.formatted(.number.locale(Locale(identifier: "en_US")).precision(.fractionLength(2)))
        return "≈ US$" + price
    }

    var receipt: String {
        guard let amount = equivalentUSD, amount > 0, amount < 0.01 else { return summary }
        let number = amount.formatted(.number.locale(Locale(identifier: "en_US")).precision(.significantDigits(3)))
        let price = priceLabel.replacingOccurrences(of: priceAmount, with: "≈ US$" + number)
        return "\(tokenLabel) · \(price) API equiv."
    }

    var priceLabel: String {
        guard equivalentUSD != nil else { return priceAmount }
        let caveat = unpriced > 0 ? " · partial" : estimatedSplits > 0 ? " · assumed split" : ""
        return priceAmount + caveat
    }

    var tokenLabel: String {
        total.map { "\($0.formatted()) tokens" } ?? "Tokens unavailable"
    }

    var splitLabel: String {
        guard input != nil || output != nil else { return "Split unavailable" }
        let partial = input.flatMap { count in output.map { count.addingReportingOverflow($0) } }
        let complete = partial?.overflow == false && partial?.partialValue == total
        return "\(input?.formatted() ?? "—") in · \(output?.formatted() ?? "—") out" + (complete ? "" : " · partial")
    }

    var summary: String { "\(tokenLabel) · \(priceLabel) API equiv." }

    private func sum(_ base: Int64?, _ new: Int64?) -> Int64? {
        guard let new else { return base }
        let (value, overflow) = (base ?? 0).addingReportingOverflow(new)
        return overflow ? nil : value
    }
}

struct UsageReport: Codable, Sendable {
    struct Group: Codable, Identifiable, Sendable {
        var id: UUID
        var kind: Kind
        var title: String
        var totals = UsageTotals()
        var requests = Set<UUID>()
    }
    var rateDate = StandardRates.date
    var estimate = "Standard API equivalent in USD. Assumes 30-minute writes, uncached input for missing splits and one request per combined total. Reasoning is part of output. Excludes unknown rates and unreported usage. Reply totals include metered follow-ups. Unsent draft requests are local to this device."
    var workspace = UsageTotals()
    var subscription = UsageTotals()
    var api = UsageTotals()
    var groups = [Group]()
    var entries = [UsageEntry]()

    func group(_ id: UUID) -> Group? { groups.first { $0.id == id } }

    func totals(for group: Group?, route: UsageEntry.Route) -> UsageTotals {
        guard let group else { return route == .api ? api : subscription }
        var result = UsageTotals()
        for entry in entries where entry.route == route && group.requests.contains(entry.id) { result.add(entry) }
        return result
    }

    init(state: LibraryState, local: [UsageEntry]) {
        var records: [UUID: UsageEntry] = [:]
        var projects = [UUID: Set<UUID>]()
        for entry in local { records[entry.id] = entry }
        for chat in state.all where chat.kind == .conversation {
            for turn in chat.record.content.conversation?.turns ?? [] {
                guard var entry = turn.recordedUsage else { continue }
                entry.chat = chat.id
                records[entry.id] = entry
                if var helper = turn.suggestionUsage, helper.assisting == entry.id, helper.id != entry.id, helper.purpose == .prediction {
                    helper.chat = chat.id
                    records[helper.id] = helper
                }
                let selected = [turn.passage].compactMap { $0 } + (turn.companions ?? [])
                let targets = selected.map(\.record) + (turn.changes ?? []).map(\.saved.record)
                for id in Set(targets) {
                    guard let item = state.current[id] else { continue }
                    if item.record.content.project != nil {
                        projects[entry.id, default: []].insert(id)
                    } else if let proposal = item.record.content.proposal, proposal.state == .accepted,
                              let project = try? proposal.proposedRecord(), project.content.project != nil,
                              state.current[project.id]?.record.content.project != nil {
                        projects[entry.id, default: []].insert(project.id)
                    }
                }
            }
        }
        entries = records.values.sorted { $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date > $1.date }
        var byID: [UUID: Group] = [:]
        for entry in entries {
            workspace.add(entry)
            if entry.route == .subscription { subscription.add(entry) } else { api.add(entry) }
            var groups = Set([entry.chat, entry.material, entry.goal].compactMap { $0 })
            if let linked = projects[entry.assisting ?? entry.id] { groups.formUnion(linked) }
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
