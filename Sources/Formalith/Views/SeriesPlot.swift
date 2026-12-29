import Charts
import SwiftUI

private struct NumericTable: Sendable {
    let names: [String]
    let rows: [[Double]]

    init(_ data: Data) throws {
        let unsupported = Problem.message("Preview needs a numeric CSV or TSV with two or more columns and at most one header row.")
        guard data.count <= 12_000_000, let text = String(data: data, encoding: .utf8) else { throw unsupported }
        let lines = text.split(whereSeparator: \.isNewline)
        guard let head = lines.first, lines.count <= 100_001 else { throw unsupported }
        let separator: Character = head.contains("\t") ? "\t" : ","
        func split(_ line: Substring) -> [String] {
            line.split(separator: separator, omittingEmptySubsequences: false).map {
                String($0).trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            }
        }
        let first = split(head)
        guard (2...40).contains(first.count) else { throw unsupported }
        let headers = first.contains { Double($0) == nil }
        names = first.enumerated().map { index, value in headers && !value.isEmpty ? value : "Column \(index + 1)" }
        var values = [[Double]]()
        for line in lines.dropFirst(headers ? 1 : 0) {
            let fields = split(line)
            let row = fields.compactMap(Double.init)
            guard fields.count == first.count, row.count == first.count, row.allSatisfy(\.isFinite) else { throw unsupported }
            values.append(row)
        }
        guard values.count > 1 else { throw unsupported }
        rows = values
    }
}

struct SeriesPlot: View {
    @EnvironmentObject var desk: Desk
    let item: Saved
    let name: String
    let digest: String
    @State private var table: NumericTable?
    @State private var issue = ""
    @State private var x = 0
    @State private var y = 1
    @State private var connected = true
    @State private var selected: Double?
    @State private var window: ClosedRange<Double>?
    @State private var anchor: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(name).subhead()
            if let table { plot(table) }
            else if !issue.isEmpty { Text(issue).font(.callout).foregroundStyle(.secondary) }
            else { ProgressView().controlSize(.small) }
        }.tableSurface().task(id: digest) {
            guard let library = desk.library else { return }
            do {
                let values = try await Task.detached { try NumericTable(library.vault.data(digest)) }.value
                try Task.checkCancellation()
                table = values
                connected = zip(values.rows, values.rows.dropFirst()).allSatisfy { $0[0] <= $1[0] }
            } catch { issue = error.localizedDescription }
        }
    }

    private func plot(_ table: NumericTable) -> some View {
        let rows = table.rows.indices.filter { window?.contains(table.rows[$0][x]) ?? true }
        let step = max(1, Int(ceil(Double(rows.count) / 1600)))
        let points = stride(from: 0, to: rows.count, by: step).map { rows[$0] }
        let index = selected.flatMap { cursor in rows.min { abs(table.rows[$0][x] - cursor) < abs(table.rows[$1][x] - cursor) } }
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                field("x", $x, table)
                field("y", $y, table)
                Toggle("Line", isOn: $connected)
                Spacer()
                Button("Reset") { window = nil; selected = nil }.disabled(window == nil)
            }
            Chart {
                ForEach(points, id: \.self) { row in
                    if connected {
                        LineMark(x: .value("x", table.rows[row][x]), y: .value("y", table.rows[row][y]))
                            .foregroundStyle(Color.jade)
                    } else {
                        PointMark(x: .value("x", table.rows[row][x]), y: .value("y", table.rows[row][y]))
                            .foregroundStyle(Color.jade).symbolSize(16)
                    }
                }
                if let index {
                    RuleMark(x: .value("x", table.rows[index][x])).foregroundStyle(Color.secondary.opacity(0.45))
                    PointMark(x: .value("x", table.rows[index][x]), y: .value("y", table.rows[index][y]))
                        .foregroundStyle(Color.rust).symbolSize(58)
                }
                if let anchor, let selected {
                    RectangleMark(xStart: .value("Start", min(anchor, selected)), xEnd: .value("End", max(anchor, selected)))
                        .foregroundStyle(Color.jade.opacity(0.13))
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    if let frame = proxy.plotFrame {
                        let origin = geo[frame].minX
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .onContinuousHover { phase in
                                if case .active(let location) = phase { selected = proxy.value(atX: location.x - origin) }
                            }
                            .gesture(DragGesture(minimumDistance: 3).onChanged { drag in
                                if anchor == nil { anchor = proxy.value(atX: drag.startLocation.x - origin) }
                                selected = proxy.value(atX: drag.location.x - origin)
                            }.onEnded { _ in
                                if let a = anchor, let b = selected, a != b {
                                    let span = min(a, b)...max(a, b)
                                    if rows.lazy.filter({ span.contains(table.rows[$0][x]) }).prefix(2).count >= 2 { window = span }
                                }
                                anchor = nil
                            })
                    }
                }
            }.frame(height: 230)
            HStack {
                if let index {
                    let row = table.rows[index]
                    let text = "\(table.names[x]) = \(row[x]), \(table.names[y]) = \(row[y])"
                    Text(text).font(.caption.monospaced()).textSelection(.enabled).lineLimit(2)
                    Spacer()
                    Button("Discuss point") {
                        desk.askAbout(item.reference(file: name, quote: text), "Explain this observation in the context of the saved experiment.")
                    }
                } else { Text("Point to inspect a sample. Drag across an interval to zoom.").font(.caption) }
            }
            Text(step > 1 ? "Displaying every \(step)th row of \(rows.count). Inspection uses all visible samples." : "\(rows.count) samples")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func field(_ title: String, _ axis: Binding<Int>, _ table: NumericTable) -> some View {
        Picker(title, selection: axis) {
            ForEach(table.names.indices, id: \.self) { index in Text(table.names[index]).tag(index) }
        }.onChange(of: axis.wrappedValue) { _, _ in window = nil; selected = nil }
    }
}
