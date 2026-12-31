import SwiftUI

struct DashboardUsage: View {
    @EnvironmentObject private var desk: Desk
    private var window: UsageWindow? {
        desk.usage.map { UsageWindow.recent($0.entries) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionTitle("Usage")
                Spacer()
                Button { desk.panel = .usage(nil) } label: {
                    Label("Details", systemImage: "arrow.up.right")
                }.buttonStyle(.plain).foregroundStyle(Theme.secondary).help("Open usage details")
            }
            if let window, !window.entries.isEmpty {
                HStack(alignment: .firstTextBaseline) {
                    Text(window.totals.tokenLabel).font(.title2.weight(.medium)).monospacedDigit()
                    Spacer()
                    Text(window.period.rawValue).font(.callout).foregroundStyle(.secondary)
                }
                UsageChart(window: window, compact: true)
                Text("\(window.totals.requests) requests · " + window.totals.priceLabel + " API equiv.")
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                Text("Token use will appear here after your first reply.").foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).tableSurface(18)
    }
}

struct UsageSplit: View {
    let title: String
    let rows: [UsageWindow.Row]
    let metric: UsageWindow.Metric
    private let colors = [Color.jade, .lake, .rust, .secondary]

    var body: some View {
        let amounts = rows.map { metric.amount($0.totals) ?? 0 }
        let total = amounts.reduce(0, +)
        VStack(alignment: .leading, spacing: 11) {
            Text(title).font(.headline)
            if total > 0 {
                GeometryReader { proxy in
                    HStack(spacing: 0) {
                        ForEach(rows.indices, id: \.self) { index in
                            Rectangle().fill(colors[index % colors.count])
                                .frame(width: proxy.size.width * amounts[index] / total)
                        }
                    }.clipShape(RoundedRectangle(cornerRadius: 4))
                }.frame(height: 10).accessibilityHidden(true)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: metric == .cost ? 214 : 154), alignment: .leading)],
                      alignment: .leading, spacing: 8) {
                ForEach(rows.indices, id: \.self) { index in
                    let row = rows[index]
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "circle.fill").font(.system(size: 8)).foregroundStyle(colors[index % colors.count])
                        Text(row.id)
                        Text(metric == .cost ? row.totals.priceLabel : row.totals.total?.formatted() ?? "—")
                            .monospacedDigit().foregroundStyle(.secondary)
                    }.font(.callout)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct UsageBreakdown: View {
    let window: UsageWindow
    let metric: UsageWindow.Metric
    @State private var by = UsageWindow.Breakdown.model
    @State private var expanded = false

    var body: some View {
        let rows = window.rows(by: by, metric: metric)
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                SectionTitle("Breakdown")
                Spacer()
                Picker("Group by", selection: $by) {
                    ForEach(UsageWindow.Breakdown.allCases, id: \.self) { Text($0.rawValue) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            HStack(spacing: 15) {
                Text(by.rawValue).frame(maxWidth: .infinity, alignment: .leading)
                Text("Share").frame(width: 60, alignment: .trailing)
                Text("Tokens").frame(width: 105, alignment: .trailing)
                Text("API equivalent").frame(width: 155, alignment: .trailing)
            }.font(.callout).foregroundStyle(.secondary).padding(.vertical, 5)
            Divider()
            ForEach(rows.prefix(expanded ? rows.count : 6)) { row in
                let share = share(row.totals)
                HStack(spacing: 15) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(row.id).fontWeight(.medium).lineLimit(2)
                        ProgressView(value: share ?? 0).tint(Color.jade)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Text(share?.formatted(.percent.precision(.fractionLength(1))) ?? "—").frame(width: 60, alignment: .trailing)
                    Text(row.totals.total?.formatted() ?? "—").frame(width: 105, alignment: .trailing)
                    Text(row.totals.priceLabel).frame(width: 155, alignment: .trailing)
                }.font(.body.monospacedDigit()).padding(.vertical, 4)
            }
            if rows.count > 6 {
                Button(expanded ? "Show fewer" : "All \(rows.count) rows") { expanded.toggle() }.buttonStyle(.link)
            }
        }.onChange(of: by) { _, _ in expanded = false }
    }

    private func share(_ totals: UsageTotals) -> Double? {
        if metric == .cost {
            guard let cost = totals.equivalentUSD, let total = window.totals.equivalentUSD, total > 0 else { return nil }
            return min(1, cost / total)
        }
        guard let count = totals.total, let total = window.totals.total, total > 0 else { return nil }
        return min(1, Double(count) / Double(total))
    }
}

struct AccountLimits: View {
    @ObservedObject private var account = AccountModels.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                SectionTitle("Current account limits")
                Spacer()
                Button("Refresh") { account.refresh(force: true) }.disabled(account.loading)
            }
            if let catalog = account.catalog, !catalog.limits.isEmpty, account.route == AgentOptions.load().route {
                ForEach(catalog.limits.indices, id: \.self) { i in
                    let limit = catalog.limits[i]
                    Text(limit.summary)
                    ProgressView(value: Double(limit.remainingPercent), total: 100).tint(Color.jade)
                }
                Text("Checked \(catalog.observed.formatted())").foregroundStyle(.secondary)
            } else {
                Text(account.failure ?? (account.loading ? "Checking account…" : "This account has no reported limits."))
            }
            Text("Limits apply across the account. Workspace and date filters only affect recorded usage.").foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading).tableSurface(18).onAppear { account.refresh() }
    }
}
