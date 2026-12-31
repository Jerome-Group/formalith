import Foundation

struct UsageWindow {
    enum Period: String, CaseIterable {
        case day = "Past 24h", week = "7 days", month = "30 days", quarter = "90 days", all = "All time"
        var days: Int? {
            switch self { case .day: 1; case .week: 7; case .month: 30; case .quarter: 90; case .all: nil }
        }
    }
    enum Breakdown: String, CaseIterable { case model = "Model", day = "Day" }
    enum Metric: String, CaseIterable {
        case tokens = "Tokens", cost = "Cost", limits = "Limits"

        func amount(_ totals: UsageTotals) -> Double? {
            if totals.requests == 0 { return 0 }
            return self == .cost ? totals.equivalentUSD : totals.total.map(Double.init)
        }
    }
    struct Bucket: Identifiable {
        var id: Date { date }
        let date: Date
        var totals = UsageTotals()
    }
    struct Row: Identifiable {
        let id: String
        let totals: UsageTotals
    }

    let period: Period
    let entries: [UsageEntry]
    let buckets: [Bucket]
    let totals: UsageTotals
    let activities: [Row]
    let accounts: [Row]
    private let calendar: Calendar

    init(_ receipts: [UsageEntry], period: Period, group: UsageReport.Group? = nil,
         route: UsageEntry.Route? = nil, now: Date = Date(), calendar: Calendar = .current) {
        self.period = period
        self.calendar = calendar
        let today = calendar.startOfDay(for: now)
        let scoped = receipts.filter {
            $0.date <= now && (group?.requests.contains($0.id) ?? true) && (route == nil || $0.route == route)
        }
        let start: Date
        if period == .day {
            start = now.addingTimeInterval(-86_400)
        } else if let days = period.days {
            start = calendar.date(byAdding: .day, value: 1 - days, to: today) ?? today
        } else {
            start = calendar.startOfDay(for: scoped.map(\.date).min() ?? today)
        }
        entries = scoped.filter { $0.date >= start }
        let days = max(1, (calendar.dateComponents([.day], from: start, to: today).day ?? 0) + 1)
        let stride = period == .day ? 1 : max(1, (days + 119) / 120)
        let count = period == .day ? 24 : (days + stride - 1) / stride
        var points = (0..<count).map { index in
            Bucket(date: period == .day ? start.addingTimeInterval(Double(index) * 3600) :
                calendar.date(byAdding: .day, value: index * stride, to: start) ?? start)
        }
        var total = UsageTotals()
        var activities = [String: UsageTotals](), accounts = [String: UsageTotals]()
        for entry in entries {
            total.add(entry)
            let activity: String
            switch entry.purpose {
            case .answer: activity = entry.chore == nil ? "Answers" : "Organization"
            case .retry: activity = "Retries"
            case .prediction, .insertion: activity = "Suggestions"
            case .merge: activity = "Merges"
            case .calculation: activity = "Calculator"
            }
            activities[activity, default: UsageTotals()].add(entry)
            accounts[entry.route == .api ? "Paid API" : "Subscription", default: UsageTotals()].add(entry)
            let index = period == .day ? Int(entry.date.timeIntervalSince(start) / 3600) :
                (calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: entry.date)).day ?? 0) / stride
            points[min(count - 1, max(index, 0))].totals.add(entry)
        }
        buckets = points
        totals = total
        func rows(_ values: [String: UsageTotals], _ order: [String]) -> [Row] {
            order.compactMap { key in values[key].map { Row(id: key, totals: $0) } }
        }
        self.activities = rows(activities, ["Answers", "Organization", "Suggestions", "Calculator", "Retries", "Merges"])
        self.accounts = rows(accounts, ["Subscription", "Paid API"])
    }

    static func recent(_ entries: [UsageEntry], now: Date = Date(), calendar: Calendar = .current) -> UsageWindow {
        let today = calendar.startOfDay(for: now)
        let last = entries.lazy.map(\.date).filter { $0 <= now }.max() ?? today
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: last), to: today).day ?? 0
        let period: Period = days < 7 ? .week : days < 30 ? .month : .all
        return UsageWindow(entries, period: period, now: now, calendar: calendar)
    }

    func rows(by field: Breakdown, metric: Metric = .tokens) -> [Row] {
        if field == .day {
            var format = Date.FormatStyle.dateTime.year().month().day()
            format.timeZone = calendar.timeZone
            let byDate = Dictionary(grouping: entries) { calendar.startOfDay(for: $0.date) }
            return byDate.keys.sorted(by: >).map { date in
                var totals = UsageTotals()
                for entry in byDate[date] ?? [] { totals.add(entry) }
                return Row(id: date.formatted(format), totals: totals)
            }
        }
        var models: [String: UsageTotals] = [:]
        for entry in entries {
            if entry.samples.isEmpty {
                models[entry.model ?? "Unknown", default: UsageTotals()].add(entry)
            }
            for (name, samples) in Dictionary(grouping: entry.samples, by: \.model) {
                var part = entry
                part.samples = samples
                models[name.nonempty ?? entry.model ?? "Unknown", default: UsageTotals()].add(part)
            }
        }
        return models.map { Row(id: $0.key, totals: $0.value) }.sorted {
            let lhs = metric.amount($0.totals) ?? -1, rhs = metric.amount($1.totals) ?? -1
            if lhs != rhs { return lhs > rhs }
            return $0.id < $1.id
        }
    }
}
