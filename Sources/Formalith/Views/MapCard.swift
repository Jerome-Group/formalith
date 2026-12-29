import SwiftUI

extension MapGraph.Edge {
    var tint: Color {
        if tentative || warning { return .rust }
        switch category {
        case .premise: return .lake
        case .membership, .component: return .secondary
        default: return .jade
        }
    }

    var explanation: String {
        [tentative ? "Tentative" : nil, label, detail.nonempty, warning ? "Check revision" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

struct MapCard: View {
    var node: MapGraph.Node?
    var center: Bool
    var selected: Bool
    var pinned: Bool
    @State private var hover = false

    private var edge: MapGraph.Edge? { node?.connections.first }
    private var tint: Color { center ? .jade : edge?.tint ?? .lake }
    private var label: String {
        guard let node else { return "Workspace" }
        if edge?.tentative == true { return "Tentative · " + (edge?.label ?? "") }
        if let edge, edge.category != .membership && edge.category != .component {
            let incoming = edge.start.record == node.item.id
            return (incoming ? "← " : "→ ") + edge.label + " · " + node.subtitle
        }
        return node.subtitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: node?.item.kind.symbol ?? "house")
                Text(label).lineLimit(1)
                Spacer(minLength: 0)
                if node?.warning == true { Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.rust) }
                if pinned { Image(systemName: "pin.fill") }
                if node?.emphasis == 5 { Image(systemName: "star.fill") }
            }.font(.system(size: 11, weight: .medium)).foregroundStyle(tint)
            Text(node?.title ?? "All work")
                .font(.system(size: center ? 15 : 13, weight: center ? .semibold : .medium, design: center ? .serif : .default))
                .foregroundStyle(Color.ink).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.horizontal, 12)
            .frame(width: MapLayout.node.width, height: MapLayout.node.height)
            .background(center ? Color.chalk : Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 11))
            .overlay {
                RoundedRectangle(cornerRadius: 11)
                    .strokeBorder(selected || hover ? Color.jade : tint.opacity(0.44),
                                  style: StrokeStyle(lineWidth: selected || hover ? 1.7 : 0.85, dash: edge?.tentative == true ? [5, 3] : []))
            }
            .onHover { hover = $0 }
            .help(center ? "Open" : "Explore")
    }
}

struct MapEvidence: View {
    @EnvironmentObject private var desk: Desk
    @Environment(\.dismiss) private var dismiss
    let graph: MapGraph
    let target: String?

    private var edges: [MapGraph.Edge] {
        if let node = graph.nodes.first(where: { $0.id == target }) { return node.connections }
        return graph.nodes.flatMap(\.connections) + graph.missing
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Connections").serif(23)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("A premise records a logical dependency. A dashed link is a tentative interpretation.")
                .foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 11) {
                    ForEach(edges, id: \.self) { edge in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Badge(edge.label, edge.tint)
                                if edge.tentative { Badge("Tentative", .rust) }
                                if edge.warning { Badge("Check revision", .rust) }
                                Spacer()
                                if let link = edge.link {
                                    Button("Edit link") { dismiss(); desk.visit(.item(link)) }.buttonStyle(.link)
                                }
                            }
                            HStack {
                                endpoint(edge.start)
                                Image(systemName: "arrow.right").foregroundStyle(.secondary)
                                endpoint(edge.end)
                            }
                            if let detail = edge.detail.nonempty {
                                Text(detail).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                        }.tableSurface(10)
                    }
                }
            }
        }.sheetSurface(570).frame(height: 480)
    }

    private func endpoint(_ ref: Reference) -> some View {
        Button(desk.state.caption(ref)) {
            dismiss()
            desk.follow(ref)
        }.buttonStyle(.link).lineLimit(3).multilineTextAlignment(.leading)
            .disabled(!desk.state.available(ref))
    }
}
