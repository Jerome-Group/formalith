import SwiftUI

struct UsagePanel: View {
    @EnvironmentObject private var desk: Desk
    let scope: UUID?
    let request: UUID?
    @State private var report: UsageReport?
    @State private var selection: UUID?
    @State private var failure = ""
    @State private var filter = ""
    @State private var page = 25

    @State private var period = UsageWindow.Period.all
    @State private var metric = UsageWindow.Metric.tokens
    @State private var route: UsageEntry.Route?
    @State private var window = UsageWindow([], period: .all)
    private var wide: Bool { desk.viewport.width >= 1260 }
    private var showsSidebar: Bool { desk.viewport.width >= 1040 }
    private var inset: CGFloat { wide ? 32 : 20 }
    @State private var reload = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetTop("Usage")
            if let report {
                let group = selection.flatMap(report.group)
                HStack(spacing: 16) {
                    Picker("Route", selection: $route) {
                        Text("All accounts").tag(nil as UsageEntry.Route?)
                        Text("Subscription").tag(UsageEntry.Route?.some(.subscription))
                        Text("Paid API").tag(UsageEntry.Route?.some(.api))
                    }.labelsHidden().fixedSize().disabled(metric == .limits)
                    Spacer()
                    periodPicker
                    Picker("Measure", selection: $metric) {
                        ForEach(UsageWindow.Metric.allCases, id: \.self) { Text($0.rawValue) }
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    Glyph("Reload requests", "arrow.clockwise") { reload += 1 }
                }
                Divider()
                if metric == .limits {
                    ScrollView { AccountLimits() }
                } else {
                    HStack(alignment: .top, spacing: wide ? 30 : 18) {
                        if showsSidebar {
                            groups(report)
                            Divider()
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            if !showsSidebar {
                                Picker("Work", selection: $selection) {
                                    Text("Workspace").tag(nil as UUID?)
                                    ForEach(report.groups) { Text(mathLabel: $0.title).tag(Optional($0.id)) }
                                }
                            }
                            summary(report, group: group, window: window)
                        }
                    }
                }
            } else if !failure.isEmpty { Text(failure).foregroundStyle(Color.rust) }
            else { ProgressView() }
        }
        .font(.body)
        .padding(inset)
        .frame(width: desk.viewport.width - max(40, desk.viewport.width * 0.048),
               height: desk.viewport.height - max(72, desk.viewport.height * 0.075))
        .background(Color.parchment)
            .task(id: reload) {
                do {
                    let library = try desk.store()
                    let state = desk.state
                    let result = try await Task.detached {
                        try UsageReport(state: state, local: UsageJournal(library.id).read())
                    }.value
                    guard !Task.isCancelled else { return }
                    if report == nil, let scope, result.group(scope) != nil { selection = scope }
                    if let selection, result.group(selection) == nil { self.selection = nil }
                    report = result
                    refreshWindow()
                } catch { failure = error.localizedDescription }
            }
            .onChange(of: selection) { _, _ in refreshWindow() }
            .onChange(of: period) { _, _ in refreshWindow() }
            .onChange(of: route) { _, _ in refreshWindow() }
    }

    private func refreshWindow() {
        guard let report else { return }
        page = 25
        window = UsageWindow(report.entries, period: period, group: selection.flatMap(report.group), route: route)
    }

    private var periodPicker: some View {
        ViewThatFits(in: .horizontal) {
            Picker("Period", selection: $period) {
                ForEach(UsageWindow.Period.allCases, id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
            Picker("Period", selection: $period) {
                ForEach(UsageWindow.Period.allCases, id: \.self) { Text($0.rawValue) }
            }.labelsHidden().fixedSize()
        }.disabled(metric == .limits)
    }

    private func groups(_ report: UsageReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Find a goal, chat or project", text: $filter).field()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    groupChoice(nil)
                    ForEach(report.groups.filter { filter.isEmpty || $0.title.localizedCaseInsensitiveContains(filter) }) { item in
                        groupChoice(item)
                    }
                }
            }
        }.frame(width: min(322, desk.viewport.width * 0.186))
    }

    private func groupChoice(_ item: UsageReport.Group?) -> some View {
        Button { selection = item?.id } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: item?.kind.symbol ?? "square.grid.2x2.fill")
                    .foregroundStyle(Color.jade).frame(width: 17)
                VStack(alignment: .leading, spacing: 4) {
                    Text(mathLabel: item?.title ?? "Whole workspace").fontWeight(.medium).lineLimit(2)
                    if let item { Text(kind(item)).font(.callout).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
            .padding(11).background(item?.id == selection ? Color.chalk : Color.clear, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).help(item?.title ?? desk.title)
            .accessibilityAddTraits(item?.id == selection ? .isSelected : [])
    }

    private func summary(_ report: UsageReport, group: UsageReport.Group?, window: UsageWindow) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: wide ? 24 : 17) {
                if let request, selection == scope, let entry = report.entries.first(where: { $0.id == request }) {
                    let helpers = report.entries.filter { $0.assisting == request }
                    let value = helpers.reduce(into: UsageTotals(entry)) { $0.add($1) }
                    DisclosureGroup("Selected reply · " + value.receipt) {
                        Text([entry.model, entry.effort].compactMap { $0 }.joined(separator: " · "))
                        ForEach(helpers) { helper in
                            Text("Next questions · " + (helper.model ?? "Unknown model") + " · " + UsageTotals(helper).receipt)
                        }
                        Text(entry.route == .subscription ? "Codex subscription" : "Paid API")
                        totals(value)
                    }
                }
                Text(mathLabel: group?.title ?? desk.title).font(.title2.weight(.medium))
                let value = window.totals
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 24) {
                        headline(value).frame(width: wide ? min(400, desk.viewport.width * 0.209) : 246, alignment: .leading)
                        UsageChart(window: window, metric: metric, height: min(408, desk.viewport.height * 0.267)).frame(minWidth: 328)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        headline(value)
                        UsageChart(window: window, metric: metric, height: min(408, desk.viewport.height * 0.267))
                    }
                }
                if value.requests > 0 {
                    Divider()
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .topLeading), count: 5),
                              alignment: .leading, spacing: 12) {
                        stat("Input", value.input)
                        stat("Cached input", value.cached)
                        stat("Output", value.output)
                        stat("Reasoning output", value.reasoning)
                        stat("Tool calls", Int64(value.tools))
                    }.padding(.vertical, 5)
                    if window.accounts.count > 1 || window.activities.count > 1 {
                        let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 38)) : AnyLayout(VStackLayout(spacing: 18))
                        layout {
                            if window.accounts.count > 1 {
                                UsageSplit(title: "By account", rows: window.accounts, metric: metric)
                            }
                            if window.activities.count > 1 {
                                UsageSplit(title: "By activity", rows: window.activities, metric: metric)
                            }
                        }
                    }
                    Divider()
                    UsageBreakdown(window: window, metric: metric)
                    DisclosureGroup("Accounting details") {
                        totals(value)
                        Text("Shared work counts once within each group and once across the workspace. Groups can overlap.")
                        Text(report.estimate)
                        Link("Standard pricing · " + report.rateDate, destination: URL(string: "https://developers.openai.com/api/docs/pricing?latest-pricing=standard")!)
                    }
                    Divider()
                    SectionTitle("Requests")
                    receipts(window.entries)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled).padding(.horizontal, 9).padding(.vertical, 6)
        }.id(selection).scrollIndicators(.automatic)
    }

    private func headline(_ value: UsageTotals) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(metric == .cost ? value.priceAmount : count(value.total))
                .font(.system(size: wide ? 43 : 34, weight: .semibold)).monospacedDigit().minimumScaleFactor(0.7)
            if metric == .cost, value.estimatedSplits > 0 { Text("Includes assumed splits").foregroundStyle(Color.rust) }
            Text(metric == .cost ? "Estimated API equivalent" : "Tokens processed").foregroundStyle(.secondary)
            Text("\(value.requests) requests · \(value.retries) retries")
            if metric != .cost { Text(value.priceLabel + " API equiv.").foregroundStyle(Color.jade) }
            else { Text(value.tokenLabel).foregroundStyle(Color.jade) }
            Text("Actual charges unavailable.").font(.caption).foregroundStyle(.secondary)
            if value.unpriced > 0 { Text("\(value.unpriced) unpriced").foregroundStyle(Color.rust) }
        }
    }

    private func stat(_ title: String, _ value: Int64?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            Text(count(value)).font(wide ? .title : .title3).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
        }
    }

    private func kind(_ group: UsageReport.Group) -> String {
        if group.kind == .conversation { return "Chat" }
        if group.kind == .subject && desk.state.ancestry(group.id).count > 1 { return "Subfield" }
        return group.kind.rawValue.capitalized
    }

    private func count(_ tokens: Int64?) -> String { tokens?.formatted() ?? "—" }

    private func totals(_ value: UsageTotals) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(value.tokenLabel).font(.title2).monospacedDigit()
            Text(value.priceLabel + " API equivalent").font(.headline).monospacedDigit()
            Text("Input \(count(value.input)) · cached \(count(value.cached)) · writes \(count(value.writes))")
            Text("Output \(count(value.output)) · reasoning \(count(value.reasoning))")
            Text("Requests \(value.requests) · reported rounds \(value.rounds) · tool calls \(value.tools)")
            Text("Retries \(value.retries) · suggestions \(value.suggestions) · incomplete \(value.incomplete)")
            Text("Actual charges unavailable. A dash indicates missing data.").foregroundStyle(.secondary)
            if value.unpriced + value.estimatedSplits + value.combined > 0 {
                Text("\(value.unpriced) unpriced · \(value.estimatedSplits) estimated splits · \(value.combined) combined totals").foregroundStyle(Color.rust)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).tableSurface()
    }

    @ViewBuilder private func receipts(_ entries: [UsageEntry]) -> some View {
        ForEach(entries.prefix(page)) { entry in
            DisclosureGroup {
                let value = UsageTotals(entry)
                Text(entry.route.rawValue.capitalized + " · " + entry.status + " · " + entry.date.formatted())
                Text(entry.timing)
                totals(value)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text([entry.chore?.capitalized ?? entry.purpose.rawValue.capitalized, entry.chore == nil ? entry.profile : nil, entry.model ?? entry.samples.first?.model, entry.effort]
                        .compactMap { $0 }.joined(separator: " · "))
                    Text(UsageTotals(entry).receipt).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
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
