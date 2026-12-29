import SwiftUI

struct MapGraph {
    struct Node: Identifiable {
        var id: UUID { saved.id }
        var saved: Saved
        var emphasis: Int
        var warning: Bool
    }
    struct Edge: Identifiable {
        let id = UUID()
        let start: Reference
        let end: Reference
        let kind: String
        let detail: String
        var tentative = false
        var link: UUID?
        var warning = false
    }
    var nodes: [Node]
    var edges: [Edge]

    init(state: LibraryState, root: UUID?, search: String, tentative: Bool, all: Bool) {
        let owner = root.flatMap { state.current[$0] }
        let goal = owner?.kind == .goal ? root : nil
        let steps = state.reviewSteps
        let warnings = Set(steps.map(\.note))
        let premises = Set(steps.map(\.id))
        var members = Set<UUID>()
        for entry in state.active {
            if entry.kind == .proposal || entry.kind == .relation { continue }
            if !all && [.result, .conversation, .annotation].contains(entry.kind) { continue }
            if let root, root != entry.id {
                if goal != nil {
                    if !entry.record.goals.contains(root) && entry.record.content.goal?.parent != root { continue }
                } else {
                    let parents = entry.record.subjects + [entry.record.content.subject?.parent].compactMap { $0 }
                    if !parents.contains(where: { state.ancestry($0).contains(root) }) { continue }
                }
            }
            if search.isEmpty || entry.id == root || entry.title.localizedCaseInsensitiveContains(search)
                || entry.record.tags.contains(where: { $0.localizedCaseInsensitiveContains(search) }) { members.insert(entry.id) }
        }
        var links: [Edge] = []
        for entry in state.active {
            let record = entry.record
            if let link = record.content.relation {
                if link.tentative && !tentative { continue }
                links.append(Edge(start: link.from, end: link.to, kind: link.kind.rawValue, detail: link.reason, tentative: link.tentative, link: record.id))
            }
            if let note = record.content.note {
                for block in note.blocks {
                    let step = entry.reference(block: block.id, quote: block.text)
                    for dependency in block.premises {
                        links.append(Edge(start: step, end: dependency.current, kind: "Uses premise", detail: dependency.reason, warning: premises.contains(ReviewStep.ID(note: entry.id, block: block.id, use: dependency.id))))
                    }
                    for citation in block.citations { links.append(Edge(start: step, end: citation, kind: "Cites", detail: citation.quote)) }
                }
                for citation in note.sources { links.append(Edge(start: entry.ref, end: citation, kind: "Study source", detail: citation.quote)) }
            }
            if let passage = record.content.annotation?.passage {
                links.append(Edge(start: entry.ref, end: passage, kind: "Annotates", detail: passage.quote))
            }
            for cite in record.content.project?.citations ?? [] {
                links.append(Edge(start: entry.ref, end: cite.source, kind: "Cites", detail: cite.key))
            }
            if case .result(let run) = record.content, let input = run.input {
                links.append(Edge(start: entry.ref, end: input, kind: run.action, detail: run.state.rawValue))
            }
        }
        nodes = members.compactMap { id in
            state.current[id].map { Node(saved: $0, emphasis: $0.record.priority(in: goal), warning: warnings.contains(id)) }
        }.sorted {
            if $0.id == root { return true }
            if $1.id == root { return false }
            if $0.emphasis != $1.emphasis { return $0.emphasis > $1.emphasis }
            if $0.saved.kind != $1.saved.kind { return $0.saved.kind.rawValue < $1.saved.kind.rawValue }
            return $0.id.uuidString < $1.id.uuidString
        }
        edges = links.filter { members.contains($0.start.record) && members.contains($0.end.record) }
    }

    func positions() -> [UUID: CGPoint] {
        var positions: [UUID: CGPoint] = [:]
        var count = 0
        var ring = 0
        while count < nodes.count {
            let size = min(max(1, 7 * ring), nodes.count - count)
            for index in 0..<size {
                let angle = 2 * Double.pi * Double(index) / Double(size) - .pi / 2 + (ring.isMultiple(of: 2) ? 0.3 : 0)
                let radius = CGFloat(ring) * 174
                positions[nodes[count + index].id] = CGPoint(x: 1.22 * radius * cos(angle), y: 0.84 * radius * sin(angle))
            }
            count += size
            ring += 1
        }
        return positions
    }
}

struct AttentionMap: View {
    @EnvironmentObject var desk: Desk
    var root: UUID?
    @State private var scale = 0.85
    @State private var position = CGSize.zero
    @GestureState private var drag = CGSize.zero
    @GestureState private var pinch = 1.0
    @State private var selected: UUID?
    @State private var query = ""
    @State private var tentative = true
    @State private var all = false

    var body: some View {
        let graph = MapGraph(state: desk.state, root: root, search: query, tentative: tentative, all: all)
        VStack(spacing: 0) {
            HStack {
                Text("Attention map").fontWeight(.semibold)
                Spacer()
                TextField("Filter nodes", text: $query).textFieldStyle(.roundedBorder).frame(maxWidth: 155)
                Menu {
                    Toggle("Tentative links", isOn: $tentative)
                    Toggle("Results, chats and annotations", isOn: $all)
                } label: { Image(systemName: "slider.horizontal.3") }.fixedSize()
                Glyph("Zoom out", "minus") { scale = max(0.2, scale / 1.2) }
                Glyph("Reset view", "scope") { position = .zero; scale = 0.85 }
                Glyph("Zoom in", "plus") { scale = min(2.5, scale * 1.2) }
            }.padding(10)
            Divider()
            if graph.nodes.isEmpty {
                Empty("No records here", "Add work to this goal or subject, or widen the filter.", symbol: "point.3.connected.trianglepath.dotted")
                Spacer()
            } else {
                GeometryReader { geo in map(graph, bounds: geo.size) }
                Divider()
                if let id = selected, let item = desk.state.current[id], graph.nodes.contains(where: { $0.id == id }) {
                    details(item, graph: graph)
                } else {
                    HStack {
                        Text("\(graph.nodes.count) records · \(graph.edges.count) links")
                        Spacer()
                        Text("Dashes indicate tentative links. Select a record for evidence.")
                    }.font(.caption).foregroundStyle(.secondary).padding(12)
                }
            }
        }
    }

    private func map(_ graph: MapGraph, bounds: CGSize) -> some View {
        let factor = max(0.2, min(2.5, scale * pinch))
        let center = CGPoint(x: bounds.width / 2 + position.width + drag.width, y: bounds.height / 2 + position.height + drag.height)
        let points = graph.positions().mapValues { point in
            CGPoint(x: center.x + point.x * factor, y: center.y + point.y * factor)
        }
        return ZStack {
            Canvas { context, _ in
                if let root, let origin = points[root] {
                    for point in points.values {
                        var path = Path()
                        path.move(to: origin)
                        path.addLine(to: point)
                        context.stroke(path, with: .color(.secondary.opacity(0.14)), lineWidth: 0.8)
                    }
                }
                for edge in graph.edges {
                    guard let a = points[edge.start.record], let b = points[edge.end.record] else { continue }
                    let on = selected == nil || edge.start.record == selected || edge.end.record == selected
                    var path = Path()
                    let bend = edge.start.record == edge.end.record ? CGPoint(x: a.x - 95, y: a.y - 134) :
                        CGPoint(x: (a.x + b.x) / 2 - 0.16 * (b.y - a.y), y: (a.y + b.y) / 2 + 0.16 * (b.x - a.x))
                    path.move(to: a)
                    path.addQuadCurve(to: b, control: bend)
                    let color = edge.warning ? Color.rust : edge.tentative ? .secondary : edge.kind == "Uses premise" ? .lake : .jade
                    context.stroke(path, with: .color(color.opacity(on ? 0.72 : 0.13)), style: StrokeStyle(lineWidth: on ? 1.7 : 0.8, dash: edge.tentative ? [5, 4] : []))
                }
            }.contentShape(Rectangle()).onTapGesture { selected = nil }
            ForEach(graph.nodes) { node in
                if let center = points[node.id], center.x > -170, center.x < bounds.width + 170,
                   center.y > -100, center.y < bounds.height + 100 {
                    nodeView(node).scaleEffect(factor).position(center)
                }
            }
        }.clipped().background(Color.parchment)
            .simultaneousGesture(DragGesture(minimumDistance: 6).updating($drag) { value, offset, _ in offset = value.translation }
                .onEnded { value in position.width += value.translation.width; position.height += value.translation.height })
            .simultaneousGesture(MagnifyGesture().updating($pinch) { value, zoom, _ in zoom = value.magnification }
                .onEnded { value in scale = max(0.2, min(2.5, scale * value.magnification)) })
    }

    private func nodeView(_ node: MapGraph.Node) -> some View {
        let emphasized = selected == node.id
        let tint = node.warning ? Color.rust : node.saved.kind == .source ? .lake : .jade
        return VStack(spacing: 4) {
            ZStack {
                Circle().fill(Color.parchment)
                Circle().fill(tint.opacity(emphasized ? 1 : 0.12))
                Circle().stroke(tint, lineWidth: emphasized ? 2.1 : 0.9)
                Image(systemName: node.warning ? "exclamationmark" : node.saved.kind.symbol)
                    .font(.system(size: CGFloat(11 + node.emphasis))).foregroundStyle(emphasized ? .white : tint)
            }.frame(width: CGFloat(20 + node.emphasis * 6), height: CGFloat(20 + node.emphasis * 6))
            Text(node.saved.title).font(.system(size: 12, weight: .medium)).lineLimit(2).multilineTextAlignment(.center)
                .padding(.horizontal, 3).background(Color.parchment)
        }.frame(width: 145).contentShape(Rectangle())
            .onTapGesture(count: 2) { desk.visit(.item(node.id)) }
            .onTapGesture { selected = node.id }
            .contextMenu { ItemMenu(item: node.saved) }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }

    private func details(_ item: Saved, graph: MapGraph) -> some View {
        let edges = graph.edges.filter { $0.start.record == item.id || $0.end.record == item.id }
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(item.title).fontWeight(.medium).lineLimit(1)
                Spacer()
                Button("Link…") { desk.panel = .connect(item.ref) }
                Button("Open") { desk.visit(.item(item.id)) }
            }
            if let root, desk.state.current[root]?.kind == .goal, item.id != root { Importance(item: item, goal: root) }
            if !edges.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(edges) { edge in
                            VStack(alignment: .leading) {
                                HStack {
                                    Badge(edge.kind, edge.warning ? .rust : .jade)
                                    if edge.tentative { Badge("Tentative", .rust) }
                                    if let link = edge.link { Button("Review link") { desk.visit(.item(link)) }.buttonStyle(.link) }
                                }
                                HStack { ReferenceButton(ref: edge.start); Image(systemName: "arrow.right"); ReferenceButton(ref: edge.end) }
                                Text(edge.detail).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 105)
            }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LinkPanel: View {
    @EnvironmentObject var desk: Desk
    var from: Reference
    @State private var other: UUID?
    @State private var section: UUID?
    @State private var kind = Relation.Kind.related
    @State private var reason = ""
    @State private var tentative = false
    private var target: Saved? { other.flatMap { desk.state.current[$0] } }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetTop("Connect passages")
            Text(desk.state.caption(from)).fontWeight(.medium)
            Picker("Relationship", selection: $kind) { ForEach(Relation.Kind.allCases, id: \.self) { Text($0.rawValue) } }
            RecordPicker(label: "To", entries: desk.state.active.filter { ![.proposal, .relation].contains($0.kind) }, selection: $other)
            if let note = target?.record.content.note {
                Picker("Section", selection: $section) {
                    Text("Whole note").tag(UUID?.none)
                    ForEach(note.blocks) { block in Text(block.text.clipped(60)).tag(Optional(block.id)) }
                }
            }
            LabeledText("Reason", $reason, "Explain the connection without assuming the same hypotheses", lines: 3)
            Toggle("Tentative", isOn: $tentative)
            Text("Use Add premise in a proof to record a logical dependency.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Save link") { save() }.keyboardShortcut(.defaultAction).disabled(other == nil || reason.trimmed.isEmpty)
            }
        }.sheetSurface(545).onChange(of: other) { _, _ in section = nil }
    }
    private func save() {
        guard let target else { return }
        desk.attempt {
            let quote = target.record.content.note?.blocks.first(where: { $0.id == section })?.text ?? ""
            let value = Relation(from: from, to: target.reference(block: section, quote: quote), kind: kind, tentative: tentative, reason: reason)
            let title = desk.state.name(from.record) + " ↔ " + target.title
            try desk.add(Record(title: title.clipped(300), content: .relation(value), goals: desk.goal.map { [$0] } ?? []), navigate: false)
            desk.panel = nil
        }
    }
}

struct RelationPage: View {
    @EnvironmentObject var desk: Desk
    var item: Saved
    @Binding var relation: Relation
    var body: some View {
        PaperScroll {
            Text("Connection").serif(27)
            if relation.tentative { Badge("Tentative", .rust) }
            ReferenceButton(ref: relation.from)
            Picker("Relationship", selection: $relation.kind) { ForEach(Relation.Kind.allCases, id: \.self) { Text($0.rawValue) } }
            ReferenceButton(ref: relation.to)
            LabeledText("Why these are related", $relation.reason, lines: 4)
            Toggle("Tentative relationship", isOn: $relation.tentative)
            Text("Confirming a link records your interpretation. A mathematical dependency needs its own premise and evidence.").foregroundStyle(.secondary)
            Button("Show attention map") { desk.visit(.map(desk.goal)) }
        }
    }
}
