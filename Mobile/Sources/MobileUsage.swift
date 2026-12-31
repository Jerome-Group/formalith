import SwiftUI

struct MobileUsage: View {
    let report: UsageReport

    var body: some View {
        let window = UsageWindow.recent(report.entries)
        Panel {
            HStack {
                SectionTitle("Usage")
                Spacer()
                NavigationLink("Details", value: Destination.usage)
                    .accessibilityLabel("Workspace usage details")
            }
            Text(window.totals.tokenLabel).font(.headline.monospacedDigit())
            UsageChart(window: window, compact: true)
            Subtitle(window.period.rawValue + " · " + window.totals.priceLabel + " API equiv.")
        }
    }
}

struct MobileUsageDetails: View {
    @Environment(MobileWorkspace.self) private var workspace
    let report: UsageReport
    @State var period: UsageWindow.Period
    @State private var metric = UsageWindow.Metric.tokens
    @State private var by = UsageWindow.Breakdown.model
    @State private var expanded = false
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let window = UsageWindow(report.entries, period: period)
        let rows = window.rows(by: by, metric: metric)
        GeometryReader { size in
            let wide = size.size.width >= 860 && textSize < .accessibility1
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 20))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
            Page(maxWidth: 1140) {
                controls
                layout {
                    summary(window, wide: wide)
                    if !rows.isEmpty {
                        breakdown(rows, total: window.totals)
                            .frame(maxWidth: wide ? min(size.size.width * 0.39, 430) : .infinity)
                    }
                }
                Subtitle("Includes saved chats in this workspace. Check your Mac for background activity and Codex limits.")
            }
        }
        .navigationTitle("Usage")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: by) { expanded = false }
        .onChange(of: period) { expanded = false }
    }

    private var controls: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Picker("Time period", selection: $period) {
                ForEach(UsageWindow.Period.allCases, id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.menu).labelsHidden().fixedSize().accessibilityIdentifier("usage-period")
            if !textSize.isAccessibilitySize { Spacer(minLength: 0) }
            Picker("Show", selection: $metric) {
                ForEach([UsageWindow.Metric.tokens, .cost], id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.segmented).frame(maxWidth: 230)
        }
    }

    private func summary(_ window: UsageWindow, wide: Bool) -> some View {
        let totals = window.totals
        return Panel {
            if !window.entries.isEmpty {
                Text(metric == .tokens ? totals.tokenLabel : totals.priceLabel)
                    .font(.title2.weight(.medium).monospacedDigit())
                let requests = totals.requests == 1 ? "1 request" : "\(totals.requests) requests"
                Subtitle(requests + " · " + (metric == .tokens
                    ? totals.priceLabel + " API equiv." : totals.tokenLabel + " · API estimate"))
            }
            if workspace.plan.connected { PlanUsage() }
            UsageChart(window: window, metric: metric, height: wide ? 310 : 204).id(period)
            if !window.entries.isEmpty {
                Divider()
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { splits(totals) }
                    VStack(alignment: .leading, spacing: 8) { splits(totals) }
                }
                CostDisclosure(value: totals, title: "Request details", saved: false)
            }
        }
    }

    @ViewBuilder private func splits(_ totals: UsageTotals) -> some View {
        stat("Input", totals.input)
        stat("Cached", totals.cached)
        stat("Output", totals.output)
    }

    private func stat(_ name: String, _ value: Int64?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).foregroundStyle(.secondary).font(.caption)
            Text(value?.formatted() ?? "—").font(.subheadline.weight(.medium).monospacedDigit())
        }
        .fixedSize().frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func breakdown(_ rows: [UsageWindow.Row], total: UsageTotals) -> some View {
        let layout = textSize > .large ? AnyLayout(VStackLayout(alignment: .leading))
            : AnyLayout(HStackLayout())
        return Panel {
            layout {
                SectionTitle("Breakdown")
                if textSize <= .large { Spacer(minLength: 0) }
                Picker("Group by", selection: $by) {
                    ForEach(UsageWindow.Breakdown.allCases, id: \.self) { Text($0.rawValue) }
                }.pickerStyle(.segmented).frame(maxWidth: 180)
            }
            ForEach(rows.prefix(expanded ? rows.count : 6)) { row in
                VStack(alignment: .leading, spacing: 5) {
                    Text(row.id).font(.headline)
                    if let amount = metric.amount(total), amount > 0,
                       let value = metric.amount(row.totals) {
                        ProgressView(value: min(1, value / amount)).tint(Theme.accent)
                            .accessibilityLabel(row.id + " share")
                    }
                    CostDisclosure(value: row.totals, saved: false)
                }
            }
            if rows.count > 6 {
                Button(expanded ? "Show fewer" : "All \(rows.count) rows") { expanded.toggle() }
            }
        }
    }
}
