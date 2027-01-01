import SwiftUI

private extension MapGraph.Node {
    var destination: Destination { .record(item.id, isPart ? ref : nil) }
    var edgeLabel: String {
        guard let edge = connections.first else { return subtitle }
        if edge.tentative { return "Tentative · " + edge.label }
        if edge.category == .component || edge.category == .membership { return subtitle }
        return (edge.start.record == item.id ? "← " : "→ ") + edge.label
    }
}

private struct LinkMap: View {
    @Environment(MobileWorkspace.self) private var workspace
    let root: Reference?
    let goal: UUID?
    @State private var camera = MapCamera()
    @State private var diagram: Bool?
    @State private var pins: [String: CGPoint] = [:]
    @Environment(\.dynamicTypeSize) private var typeSize

    private var store: MapPins {
        let space = workspace.folder?.id.uuidString ?? ""
        return MapPins(key: "pins." + space + "." + (root?.mapKey ?? MapLayout.overview))
    }

    var body: some View {
        let graph = MapGraph(state: workspace.state, root: root?.record, anchor: root, goal: goal,
                             query: camera.query, tentative: camera.tentative, all: camera.all)
        let items = graph.displayed(camera.display)
        GeometryReader { frame in
            let visual = diagram ?? (frame.size.width >= 690 && !typeSize.isAccessibilitySize)
            VStack(spacing: 0) {
                if let center = graph.center {
                    header(center, graph: graph)
                    Divider()
                }
                if root != nil && graph.center == nil {
                    ContentUnavailableView("Record unavailable", systemImage: "doc.questionmark")
                } else if items.isEmpty {
                    if graph.nodes.isEmpty && camera.query.isEmpty {
                        ContentUnavailableView("No connections yet", systemImage: Shelf.map.icon,
                                               description: Text("Linked work and individual sections appear here."))
                    } else {
                        ContentUnavailableView("Nothing matches these filters", systemImage: "line.3.horizontal.decrease")
                    }
                } else if visual {
                    MapDiagram(graph: graph, items: items, camera: $camera, pins: $pins)
                } else {
                    list(graph, items: items)
                }
            }
            .toolbar {
                JumpButton(title: Shelf.map.rawValue)
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button(visual ? "List" : "Diagram", systemImage: visual ? "list.bullet" : Shelf.map.icon) {
                        diagram = !visual
                    }
                    Menu {
                        if root == nil {
                            Toggle("All records", isOn: $camera.all)
                        } else {
                            Picker("Connections", selection: $camera.display) {
                                ForEach(MapGraph.Display.allCases, id: \.self) { option in Text(option.rawValue).tag(option) }
                            }
                            Toggle("Include tentative links", isOn: $camera.tentative)
                        }
                        if visual {
                            Button("Reset positions", systemImage: "arrow.counterclockwise") {
                                pins.removeAll()
                                camera.zoom = 1
                                camera.offset = .zero
                            }
                        }
                    } label: { Label("Map options", systemImage: "slider.horizontal.3") }
                }
            }
        }
        .navigationTitle("Map")
        .navigationBarTitleDisplayMode(.inline)
        .background(Theme.paper.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
        .searchable(text: $camera.query, prompt: root == nil ? "Find any record" : "Filter connections")
        .onAppear { pins = store.read() }
        .onChange(of: pins) { _, next in store.save(next) }
        .onChange(of: items.map(\.id)) { _, _ in camera.page = 0 }
    }

    private func header(_ center: MapGraph.Node, graph: MapGraph) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    NavigationLink("Map", value: Destination.map(nil, nil))
                    ForEach(graph.ancestors) { item in
                        Image(systemName: "chevron.forward").font(.caption2)
                        NavigationLink(MathLabel.plain(item.record.displayTitle), value: Destination.map(item.ref, graph.goal))
                    }
                }
                .font(.subheadline).foregroundStyle(Theme.accent)
            }
            HStack(spacing: 10) {
                NavigationLink(value: center.destination) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(mathLabel: center.title).font(.system(.title3, design: .serif, weight: .semibold))
                            .lineLimit(2).multilineTextAlignment(.leading)
                        Text("Open " + center.subtitle).font(.subheadline).foregroundStyle(Theme.accent).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                if !graph.missing.isEmpty || graph.nodes.contains(where: { !$0.connections.isEmpty }) {
                    NavigationLink(value: Destination.edges(root: root, goal: goal, query: camera.query,
                                                              tentative: camera.tentative, all: camera.all)) {
                        Label("Explain connections", systemImage: "info.circle")
                            .labelStyle(.iconOnly).frame(width: 44, height: 44)
                    }
                }
            }
        }.padding(.horizontal, 20).padding(.vertical, 10)
    }

    private func list(_ graph: MapGraph, items: [MapGraph.Node]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(items) { node in
                    HStack(spacing: 6) {
                        NavigationLink(value: Destination.map(node.ref, graph.goal)) {
                            HStack(alignment: .center, spacing: 14) {
                                Glyph(name: node.item.kind.glyph)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(node.edgeLabel).foregroundStyle(Theme.accent).font(.subheadline.weight(.medium))
                                    Text(mathLabel: node.displayTitle).font(.subheadline.weight(.semibold)).lineLimit(3)
                                    if let reason = node.connections.first?.detail.nonempty {
                                        Subtitle(reason).lineLimit(2)
                                    }
                                    if node.warning { Label("Check revision", systemImage: "exclamationmark.triangle").font(.footnote) }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.vertical, 14).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Explore connections")
                        NavigationLink(value: node.destination) {
                            Image(systemName: "arrow.up.right.square").frame(width: 44, height: 44)
                        }.accessibilityLabel("Open " + node.title)
                    }
                    Divider()
                }
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: 780)
        }
    }
}

struct MapConnections: View {
    let graph: MapGraph

    var body: some View {
        Page(maxWidth: 760) {
            ForEach(graph.nodes) { node in
                SectionTitle(node.displayTitle)
                ForEach(node.connections, id: \.self) { edge in
                    Panel {
                        ReferenceLink(reference: edge.start)
                        Label(edge.explanation, systemImage: edge.warning ? "exclamationmark.triangle" : "arrow.down")
                        ReferenceLink(reference: edge.end)
                        if let link = edge.link {
                            NavigationLink("Open connection", value: Destination.record(link))
                        }
                    }
                }
            }
            if !graph.missing.isEmpty {
                SectionTitle("Unavailable connections")
                ForEach(graph.missing, id: \.self) { edge in Text(edge.explanation) }
            }
        }
        .navigationTitle("Connections")
        .toolbar { JumpButton(title: "Connections") }
    }
}
private struct MapDiagram: View {
    let graph: MapGraph
    let items: [MapGraph.Node]
    @Binding var camera: MapCamera
    @Binding var pins: [String: CGPoint]
    @GestureState private var magnification: CGFloat = 1
    @GestureState private var pan = CGSize.zero
    @GestureState private var moving: Drag?
    @FocusState private var focused: String?

    private struct Drag {
        let key: String
        let translation: CGSize
    }

    private var center: String { graph.center?.id ?? MapLayout.overview }

    var body: some View {
        GeometryReader { frame in
            let size = CGSize(width: frame.size.width, height: max(1, frame.size.height - 64))
            let count = MapLayout.pageSize(size)
            let last = max(0, (items.count - 1) / count)
            let page = min(camera.page, last)
            let visible = Array(items.dropFirst(page * count).prefix(count))
            let layout = MapLayout(size: size, center: center, nodes: visible.map(\.id), pins: pins)
            let scale = max(0.35, min(4, camera.zoom * magnification)) * layout.fit
            ZStack {
                Theme.paper.contentShape(Rectangle())
                    .gesture(DragGesture().updating($pan) { value, state, _ in
                        state = value.translation
                    }.onEnded { value in
                        camera.offset.width += value.translation.width
                        camera.offset.height += value.translation.height
                    })
                Canvas { context, _ in
                    let start = position(center, layout, scale)
                    for node in visible {
                        let end = position(node.id, layout, scale)
                        var path = Path()
                        path.move(to: start)
                        let x = (start.x + end.x) / 2
                        path.addCurve(to: end, control1: CGPoint(x: x, y: start.y), control2: CGPoint(x: x, y: end.y))
                        let tentative = node.connections.first?.tentative == true
                        context.stroke(path, with: .color(node.warning ? .orange : Theme.accent.opacity(0.5)),
                                       style: StrokeStyle(lineWidth: 1.4, dash: tentative ? [6, 4] : []))
                    }
                }
                .allowsHitTesting(false)
                ForEach(visible) { node in
                    tile(node, key: node.id, to: .map(node.ref, graph.goal), layout: layout, scale: scale)
                }
                tile(graph.center, key: center, to: graph.center?.destination, layout: layout, scale: scale)
            }
            .clipped()
            .coordinateSpace(name: "diagram")
            .simultaneousGesture(MagnifyGesture().updating($magnification) { value, state, _ in
                state = value.magnification
            }.onEnded { value in
                camera.zoom = max(0.35, min(4, camera.zoom * value.magnification))
            })
            .overlay(alignment: .bottom) { controls(page, last) }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                let dx: CGFloat = press.key == .leftArrow ? -1 : press.key == .rightArrow ? 1 : 0
                let dy: CGFloat = press.key == .upArrow ? -1 : press.key == .downArrow ? 1 : 0
                guard let next = layout.next(from: focused ?? center, dx: dx, dy: dy) else { return .ignored }
                focused = next
                return .handled
            }
        }
    }

    private func controls(_ page: Int, _ last: Int) -> some View {
        HStack(spacing: 2) {
            if last > 0 {
                Button("Previous group", systemImage: "chevron.left") { camera.page = page - 1; fit() }
                    .disabled(page == 0)
                Text("\(page + 1) / \(last + 1)").monospacedDigit().font(.subheadline)
                Button("Next group", systemImage: "chevron.right") { camera.page = page + 1; fit() }
                    .disabled(page == last)
            }
            Spacer()
            Button("Zoom out", systemImage: "minus.magnifyingglass") { camera.zoom = max(0.35, camera.zoom / 1.25) }
            Button("Fit", systemImage: "arrow.up.left.and.arrow.down.right", action: fit)
            Button("Zoom in", systemImage: "plus.magnifyingglass") { camera.zoom = min(4, camera.zoom * 1.25) }
        }
        .labelStyle(.iconOnly).buttonStyle(.bordered).controlSize(.large)
        .padding(.horizontal, 12).padding(.vertical, 8).background(.bar)
    }

    private func fit() {
        camera.zoom = 1
        camera.offset = .zero
    }

    private func position(_ key: String, _ layout: MapLayout, _ scale: CGFloat) -> CGPoint {
        let point = layout.points[key] ?? .zero
        let delta = moving?.key == key ? moving?.translation ?? .zero : .zero
        return CGPoint(x: layout.size.width / 2 + point.x * scale + camera.offset.width + pan.width + delta.width,
                       y: layout.size.height / 2 + point.y * scale + camera.offset.height + pan.height + delta.height)
    }

    private func tile(_ node: MapGraph.Node?, key: String, to destination: Destination?,
                      layout: MapLayout, scale: CGFloat) -> some View {
        let home = key == center
        let pinned = pins[key] != nil
        let title = node?.title ?? "All work"
        let badge = node?.edgeLabel ?? "Workspace"
        let warning = node?.warning == true
        let color = home ? Theme.onAccent : Theme.ink
        let body = VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: node?.item.kind.glyph ?? "house")
                Text(badge).lineLimit(1)
                Spacer(minLength: 0)
                if warning { Image(systemName: "exclamationmark.triangle") }
                if pinned { Image(systemName: "pin.fill") }
                if node?.emphasis == 5 { Image(systemName: "star.fill") }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(home ? Theme.onAccent : Theme.accent)
            Text(mathLabel: node?.displayTitle ?? title).font(.system(size: home ? 16 : 15, weight: .medium, design: home ? .serif : .default))
                .foregroundStyle(color).lineLimit(2).multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 12)
        .frame(width: MapLayout.node.width, height: MapLayout.node.height, alignment: .leading)
        .background(home ? Theme.accent : Theme.card, in: RoundedRectangle(cornerRadius: 13))
        .overlay {
            RoundedRectangle(cornerRadius: 13)
                .strokeBorder(warning ? Color.orange : Theme.accent.opacity(focused == key ? 1 : 0.45),
                              style: StrokeStyle(lineWidth: focused == key ? 2 : 1,
                                                 dash: node?.connections.first?.tentative == true ? [6, 4] : []))
        }
        return Group {
            if let destination {
                NavigationLink(value: destination) { body }.focused($focused, equals: key)
            } else {
                body
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel((home ? "Open " : "Explore ") + title + ", " + badge)
        .contextMenu {
            if let node {
                NavigationLink("Open record", value: node.destination)
            }
            Button(pinned ? "Unpin" : "Pin", systemImage: pinned ? "pin.slash" : "pin") {
                pins[key] = pinned ? nil : layout.points[key]
            }
        }
        .highPriorityGesture(DragGesture(minimumDistance: 9, coordinateSpace: .named("diagram"))
            .updating($moving) { value, state, _ in state = Drag(key: key, translation: value.translation) }
            .onEnded { value in
                guard var point = layout.points[key], scale > 0 else { return }
                point.x += value.translation.width / scale
                point.y += value.translation.height / scale
                pins[key] = layout.confined(point)
            })
        .scaleEffect(scale)
        .position(position(key, layout, scale))
        .zIndex(moving?.key == key ? 1 : 0)
    }
}

struct MobileMap: View {
    @Environment(MobileWorkspace.self) private var workspace
    @Environment(\.dynamicTypeSize) private var typeSize
    let root: Reference?
    let goal: UUID?
    @State private var allLinks = false

    var body: some View {
        if let root, root.block == nil, let item = workspace.state.current[root.record],
           let plan = item.record.content.goal {
            VStack(spacing: 0) {
                Picker("Map", selection: $allLinks) {
                    Text("Roadmap").tag(false)
                    Text("All links").tag(true)
                }.pickerStyle(.segmented).frame(maxWidth: 360).padding(.horizontal).padding(.vertical, 8)
                if allLinks { LinkMap(root: root, goal: goal) }
                else {
                    GeometryReader { frame in
                        Page(maxWidth: 1120) {
                            NavigationLink(value: Destination.record(item.id)) {
                                Label(MathLabel.plain(item.title), systemImage: "scope").font(.system(.title2, design: .serif, weight: .semibold))
                                    .multilineTextAlignment(.leading)
                            }.buttonStyle(.plain)
                            if let objective = plan.objective.nonempty { MathText(objective) }
                            let materials = GoalMaterials(item, in: workspace.state)
                            if frame.size.width >= 790 && !typeSize.isAccessibilitySize {
                                HStack(alignment: .top, spacing: 25) {
                                    steps(plan, item: item)
                                    supporting(materials, guide: workspace.overview.courses[item.id]).frame(width: min(410, frame.size.width * 0.39))
                                }
                            } else {
                                steps(plan, item: item)
                                supporting(materials, guide: workspace.overview.courses[item.id])
                            }
                        }
                    }.toolbar { JumpButton(title: workspace.folder?.name ?? "Go to") }
                }
            }.background(Theme.paper).navigationBarTitleDisplayMode(.inline)
        } else { LinkMap(root: root, goal: goal) }
    }

    private func steps(_ plan: Goal, item: Saved) -> some View {
        let focus = item.resumeStep(in: workspace.state)?.id
        return VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Reading path")
            if plan.path.isEmpty { Subtitle("Open the goal to add a step and its reading.") }
            ForEach(Array(plan.path.enumerated()), id: \.element.id) { position, step in
                let active = step.id == focus
                HStack(alignment: .top, spacing: 11) {
                    VStack(spacing: 6) {
                        Text((position + 1).formatted()).font(.subheadline.weight(.semibold).monospacedDigit())
                            .frame(width: 32, height: 32).foregroundStyle(active ? Theme.onAccent : Theme.secondary)
                            .background(active ? Theme.accent : Theme.control, in: Circle())
                        if position < plan.path.count - 1 {
                            Rectangle().fill(Theme.border).frame(width: 2)
                            Image(systemName: "chevron.down").font(.caption2).foregroundStyle(Theme.secondary)
                        }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        NavigationLink(value: Destination.record(item.id, item.reference(block: step.id))) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(workspace.overview.courses[item.id]?.row(for: step)?.mapLabel ?? step.stage.rawValue)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(step.stage == .revisit ? Theme.warning : active ? Theme.accent : Theme.secondary)
                                Text(mathLabel: step.displayTitle).font(.headline).multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(step.title)
                        if active, let reason = step.reason.nonempty { MathText(reason) }
                        if let ref = step.source {
                            ReferenceLink(reference: ref, compact: true)
                                .frame(minHeight: 44).accessibilityIdentifier("step-reading-\(position)")
                        }
                    }
                    .padding(12).background(active ? Theme.card : Color.clear, in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func supporting(_ materials: GoalMaterials, guide: CourseGuide?) -> some View {
        let work = materials.work.filter { $0.kind != .exercise || guide?.represented.contains($0.id) != true }
        return VStack(alignment: .leading, spacing: 14) {
            if !work.isEmpty {
                SectionTitle("Work in this goal")
                Panel {
                    ForEach(work) { item in
                        NavigationLink(value: Destination.record(item.id)) { EntryRow(saved: item) }.buttonStyle(.plain)
                        if item.id != work.last?.id { Divider() }
                    }
                }
            }
            if materials.sources.count == 1, let source = materials.sources.first {
                SectionTitle("Source")
                ReferenceLink(reference: source.ref)
            } else if !materials.sources.isEmpty {
                DisclosureGroup("Sources · \(materials.sources.count)") {
                    ForEach(materials.sources) { item in
                        ReferenceLink(reference: item.ref).frame(minHeight: 44, alignment: .leading)
                    }
                }.disclosureGroupStyle(SourceDisclosureStyle())
            }
        }
    }
}
