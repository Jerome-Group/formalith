import SwiftUI

struct UsagePanel: View {
    @EnvironmentObject private var desk: Desk
    @State private var report: UsageReport?
    @State private var selection: UUID?
    @State private var failure = ""
    @State private var filter = ""
    @State private var page = 25

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SheetTop("Model usage")
            if let report {
                let group = report.groups.first { $0.id == selection }
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading) {
                        TextField("Find work", text: $filter)
                        List(selection: $selection) {
                            ForEach(report.groups.filter { filter.isEmpty || $0.title.localizedCaseInsensitiveContains(filter) }) { item in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title).lineLimit(2)
                                    Text(kind(item) + " · " + count(item.totals.total)).font(.caption).foregroundStyle(.secondary)
                                }.tag(item.id)
                            }
                        }.listStyle(.sidebar)
                        Button("All workspace usage") { selection = nil }.buttonStyle(.link)
                    }.frame(width: 205)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 9) {
                            Text(group?.title ?? "Workspace").font(.headline)
                            totals(group?.totals ?? report.workspace)
                            if group == nil {
                                DisclosureGroup("Subscription") { totals(report.subscription) }
                                DisclosureGroup("Paid API") { totals(report.api) }
                            }
                            Text("Shared work counts once within each group and once across the workspace. Group totals can overlap.")
                            Text(report.estimate)
                            Link("Standard pricing · " + report.rateDate, destination: URL(string: "https://developers.openai.com/api/docs/pricing?latest-pricing=standard")!)
                            Divider()
                            receipts(report, group: group)
                        }.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled).padding(.horizontal, 4)
                    }.id(selection)
                }
            } else if !failure.isEmpty { Text(failure).foregroundStyle(Color.rust) }
            else { ProgressView() }
        }.padding(20).frame(width: min(820, desk.viewport.width - 70), height: min(645, desk.viewport.height - 80))
            .task {
                do {
                    let library = try desk.store()
                    let state = desk.state
                    let result = try await Task.detached {
                        try UsageReport(state: state, local: UsageJournal(library.id).read())
                    }.value
                    report = result
                    if result.groups.contains(where: { $0.id == desk.activeChat }) { selection = desk.activeChat }
                } catch { failure = error.localizedDescription }
            }
            .onChange(of: selection) { _, _ in page = 25 }
    }

    private func kind(_ group: UsageReport.Group) -> String {
        if group.kind == .conversation { return "Chat" }
        if group.kind == .subject && desk.state.ancestry(group.id).count > 1 { return "Subfield" }
        return group.kind.rawValue.capitalized
    }

    private func count(_ tokens: Int64?) -> String { tokens?.formatted() ?? "—" }

    private func totals(_ value: UsageTotals) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(count(value.total)) tokens").font(.title2).monospacedDigit()
            Text("Input \(count(value.input)) · cached \(count(value.cached)) · writes \(count(value.writes))")
            Text("Output \(count(value.output)) · reasoning \(count(value.reasoning))")
            Text("Requests \(value.requests) · reported rounds \(value.rounds) · tool calls \(value.tools)")
            Text("Retries \(value.retries) · suggestions \(value.suggestions) · incomplete \(value.incomplete)")
            if let usd = value.equivalentUSD {
                Text("≈ " + usd.formatted(.currency(code: "USD").precision(.fractionLength(6))) + " API equivalent")
                    .font(.headline)
            } else { Text("API equivalent unavailable") }
            Text("Actual charges unavailable. A dash indicates missing data.").foregroundStyle(.secondary)
            if value.unpriced + value.estimatedSplits + value.combined > 0 {
                Text("\(value.unpriced) unpriced · \(value.estimatedSplits) estimated splits · \(value.combined) combined totals").foregroundStyle(Color.rust)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).tableSurface()
    }

    @ViewBuilder private func receipts(_ report: UsageReport, group: UsageReport.Group?) -> some View {
        let entries = report.entries.filter { group?.requests.contains($0.id) ?? true }
        ForEach(entries.prefix(page)) { entry in
            DisclosureGroup {
                let value = UsageTotals(entry)
                Text(entry.route.rawValue.capitalized + " · " + entry.status + " · " + entry.date.formatted())
                Text(entry.timing)
                totals(value)
            } label: {
                Text([entry.purpose.rawValue.capitalized, entry.model ?? entry.samples.first?.model, entry.effort]
                    .compactMap { $0 }.joined(separator: " · "))
            }
        }
        if entries.count > page { Button("Show older requests") { page += 25 } }
    }
}

extension UsageEntry {
    var timing: String {
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1))
        return "\(seconds.formatted(format))s elapsed · \(active.formatted(format))s active"
    }
}
