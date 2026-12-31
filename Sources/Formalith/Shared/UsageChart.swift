import SwiftUI
import Charts

struct UsageChart: View {
    private let accent = Theme.accent
    private let missing = Theme.warning
    let window: UsageWindow
    var metric = UsageWindow.Metric.tokens
    var compact = false
    var height: CGFloat = 230
    @State private var selection: Date?

    private var cost: Bool { metric == .cost }
    private var picked: UsageWindow.Bucket? {
        guard let selection else { return nil }
        return window.buckets.min { abs($0.date.timeIntervalSince(selection)) < abs($1.date.timeIntervalSince(selection)) }
    }

    var body: some View {
        if window.entries.isEmpty || metric.amount(window.totals) == nil {
            VStack(alignment: .leading, spacing: 7) {
                Label(window.entries.isEmpty ? "No requests in this period" : "No reported values",
                      systemImage: "chart.xyaxis.line").font(.headline)
                Text(window.entries.isEmpty ? "Try a longer period or a different account." :
                     "Open request details to check what was reported.").foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, minHeight: compact ? 78 : 135, alignment: .leading)
        } else {
            let picked = picked
            VStack(alignment: .leading, spacing: 8) {
                if !compact {
                    HStack {
                        Text(window.period == .day ? "Hourly usage" : window.period == .all ? "Usage over time" : "Daily usage")
                            .font(.headline)
                        Spacer()
                        if let point = picked {
                            Text(point.date, format: window.period == .day ? .dateTime.hour().minute() : .dateTime.month().day().year())
                            Text(point.totals.requests == 0 ? "No requests" : cost ? point.totals.priceLabel : point.totals.tokenLabel)
                        }
                    }.font(.callout.monospacedDigit()).frame(minHeight: 22)
                }
                Chart {
                    ForEach(window.buckets) { point in
                        if let amount = metric.amount(point.totals) {
                            AreaMark(x: .value("Time", point.date), y: .value(cost ? "Estimated US dollars" : "Tokens", amount))
                                .foregroundStyle(LinearGradient(colors: [accent.opacity(0.28), accent.opacity(0.02)],
                                                                startPoint: .top, endPoint: .bottom))
                            LineMark(x: .value("Time", point.date), y: .value(cost ? "Estimated US dollars" : "Tokens", amount))
                                .foregroundStyle(accent).lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round))
                            if window.buckets.count < 12 || point.date == picked?.date {
                                PointMark(x: .value("Time", point.date), y: .value("Value", amount))
                                    .foregroundStyle(accent).symbolSize(23)
                            }
                        } else {
                            PointMark(x: .value("Time", point.date), y: .value("Missing data", 0))
                                .foregroundStyle(missing).accessibilityLabel("Unavailable")
                        }
                    }
                    if let point = picked {
                        RuleMark(x: .value("Selected period", point.date))
                            .foregroundStyle(Color.secondary.opacity(0.55))
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { tick in
                        AxisGridLine()
                        if !compact, let number = tick.as(Double.self) {
                            AxisValueLabel(anchor: .trailing) {
                                if cost { Text(number.formatted(.currency(code: "USD").precision(.fractionLength(0...4)))) }
                                else { Text(number.formatted(.number.notation(.compactName))) }
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: compact ? 3 : 5)) { _ in
                        AxisValueLabel(format: window.period == .day ? .dateTime.hour() : .dateTime.month(.abbreviated).day(), anchor: .top)
                    }
                }
                .chartXSelection(value: $selection)
                .chartOverlay { proxy in
                    #if os(macOS)
                    GeometryReader { geometry in
                        Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                            if case .active(let cursor) = phase, let plot = proxy.plotFrame,
                               geometry[plot].contains(cursor) {
                                selection = proxy.value(atX: cursor.x - geometry[plot].minX, as: Date.self)
                            } else { selection = nil }
                        }
                    }
                    #else
                    EmptyView()
                    #endif
                }
                .frame(height: compact ? 94 : height)
            }
        }
    }
}
