import SwiftUI

struct AttentionMap: View {
    @EnvironmentObject private var desk: Desk
    var root: UUID?
    @State private var camera = MapCamera()
    @State private var pins = [String: CGPoint]()
    @State private var evidence = false
    @FocusState private var keyboard: Bool
    @GestureState private var pan = CGSize.zero
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var moving: (String, CGSize)?

    private var graph: MapGraph {
        MapGraph(state: desk.state, root: root, anchor: desk.location.anchor, goal: desk.goal,
                 query: camera.query, tentative: camera.tentative, all: camera.all)
    }

    private func store(_ key: String) -> MapPins {
        MapPins(key: desk.viewKey("map.v1." + key, goalID: desk.goal))
    }

    var body: some View {
        let graph = graph
        let key = graph.center?.id ?? MapLayout.overview
        let storage = store(key)
        let content = graph.displayed(camera.display)
        return VStack(spacing: 0) {
            header(graph)
            Divider()
            if root != nil && graph.center == nil {
                Empty("Missing record", "Go back or open the workspace map.")
                Spacer()
            } else if root == nil && graph.nodes.isEmpty {
                Empty(camera.query.isEmpty ? "Start with a question" : "No match",
                      camera.query.isEmpty ? "Create a goal or import a source. Its connections will appear here." : "Try a shorter title or a tag.")
                if camera.query.isEmpty {
                    Button("Ask a question") { desk.focusAgent() }
                } else {
                    Button("Clear filter") { camera.query = "" }
                }
                Spacer()
            } else {
                GeometryReader { geo in
                    let count = MapLayout.pageSize(geo.size)
                    let last = max(0, (content.count - 1) / count)
                    let page = min(camera.page, last)
                    let nodes = Array(content.dropFirst(page * count).prefix(count))
                    let layout = MapLayout(size: geo.size, center: key, nodes: nodes.map(\.id), pins: pins)
                    stage(graph, key: key, items: nodes, layout: layout)
                        .overlay(alignment: .bottomTrailing) {
                            if last > 0 { pager(page, last: last) }
                        }
                }
                Divider()
                details(graph)
            }
        }.background(Color.parchment)
            .onAppear {
                camera = desk.mapViews[storage.key] ?? MapCamera()
                pins = storage.read()
                keyboard = true
            }
            .onDisappear {
                desk.mapViews[storage.key] = camera
                if desk.visibleMap?.center == key { desk.visibleMap = nil }
            }
            .onChange(of: camera.query) { _, _ in page(0) }
            .onChange(of: camera.display) { _, _ in page(0) }
            .onChange(of: camera.all) { _, _ in page(0) }
            .onChange(of: camera.tentative) { _, _ in page(0) }
            .onChange(of: pins) { _, value in storage.save(value) }
            .sheet(isPresented: $evidence) {
                MapEvidence(graph: graph, target: camera.focused).environmentObject(desk).modifier(SheetDismissal())
            }
    }

    private func header(_ graph: MapGraph) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Button { desk.visit(.map(nil)) } label: { Label("Workspace", systemImage: "point.3.connected.trianglepath.dotted") }
                    .buttonStyle(.link).fixedSize()
                if let home = graph.center {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            ForEach(graph.ancestors) { parent in
                                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                                Button(MathLabel.plain(parent.title)) { desk.visit(.map(parent.id)) }.buttonStyle(.link)
                            }
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                            Text(mathLabel: home.title).fontWeight(.semibold)
                        }.fixedSize()
                        HStack(spacing: 6) {
                            if !graph.ancestors.isEmpty {
                                Menu {
                                    ForEach(graph.ancestors) { parent in
                                        Button(MathLabel.plain(parent.title)) { desk.visit(.map(parent.id)) }
                                    }
                                } label: { MenuGlyph("Parent maps", "ellipsis") }
                                    .menuStyle(.borderlessButton).fixedSize().help("Parent maps").accessibilityLabel("Parent maps")
                            }
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                            Text(mathLabel: home.title).lineLimit(1).fontWeight(.semibold).help(home.title)
                        }
                    }
                }
                Spacer(minLength: 0)
            }.font(.callout)
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(root == nil ? "Find anywhere" : "Filter connections", text: $camera.query)
                    .textFieldStyle(.plain).frame(maxWidth: 220).onSubmit { keyboard = true }
                if !camera.query.isEmpty { Glyph("Clear filter", "xmark.circle.fill") { camera.query = "" } }
                Spacer(minLength: 0)
                if camera.display != .together || (graph.nodes.contains(where: \.isPart) && graph.nodes.contains(where: { !$0.isPart })) {
                    Picker("Show", selection: $camera.display) {
                        ForEach(MapGraph.Display.allCases, id: \.self) { Text($0.rawValue) }
                    }.labelsHidden().pickerStyle(.segmented).controlSize(.small).frame(width: 150)
                }
                Menu {
                    if root == nil { Toggle("All objects", isOn: $camera.all) }
                    else { Toggle("Tentative links", isOn: $camera.tentative) }
                    Divider()
                    Button("Reset positions") { reset() }.disabled(pins.isEmpty)
                    Button("Keyboard shortcuts") {
                        desk.panel = .inspect("Map shortcuts", "Arrows move focus between neighbours. Return explores a node. Command-Return opens it. P pins or unpins it. Drag a node to place it, or drag the background to pan. Escape returns to the center.")
                    }
                } label: { MenuGlyph("Map options", "slider.horizontal.3") }
                    .fixedSize().menuIndicator(.hidden).menuStyle(.borderlessButton)
                    .help("Map options").accessibilityLabel("Map options")
                Glyph("Zoom out", "minus") { zoom(1 / 1.2) }
                Glyph("Fit", "scope") { fit() }
                Glyph("Zoom in", "plus") { zoom(1.2) }
                Glyph("Reset positions", "arrow.counterclockwise") { reset() }
            }
        }.padding(.horizontal, 14).padding(.vertical, 9)
    }

    private func pager(_ number: Int, last: Int) -> some View {
        HStack(spacing: 3) {
            Glyph("Previous neighbors", "chevron.left") { page(number - 1) }.disabled(number == 0)
            Text("\(number + 1) / \(last + 1)").font(.caption).monospacedDigit()
            Glyph("Next neighbors", "chevron.right") { page(number + 1) }.disabled(number == last)
        }.padding(.horizontal, 3).background(.regularMaterial, in: Capsule()).padding(6)
    }

    private func page(_ n: Int) {
        camera.page = max(n, 0)
        camera.focused = nil
        fit()
    }

    private func reset() { pins = [:]; fit() }
    private func fit() { camera.zoom = 1; camera.offset = .zero }
    private func zoom(_ factor: CGFloat) { camera.zoom = min(max(camera.zoom * factor, 0.35), 4) }

    private func stage(_ graph: MapGraph, key: String, items: [MapGraph.Node], layout: MapLayout) -> some View {
        let factor = layout.fit * camera.zoom * pinch
        let centered = CGPoint(x: layout.size.width / 2 + camera.offset.width + pan.width,
                               y: layout.size.height / 2 + camera.offset.height + pan.height)
        let points = layout.points.reduce(into: [String: CGPoint]()) { result, pair in
            let delta = moving?.0 == pair.key ? moving?.1 ?? .zero : .zero
            result[pair.key] = CGPoint(x: centered.x + factor * pair.value.x + delta.width,
                                       y: centered.y + factor * pair.value.y + delta.height)
        }
        let selected = items.first { $0.id == camera.focused } ?? graph.center
        let snapshot = MapSnapshot(center: key, points: points, pins: pins, zoom: factor,
                                   focus: selected?.id, visible: items.map(\.ref))
        return ZStack {
            Canvas { context, _ in
                guard let start = points[key] else { return }
                for item in items {
                    guard let end = points[item.id] else { continue }
                    let edge = item.connections.first
                    let active = camera.focused == item.id
                    var path = Path()
                    path.move(to: start)
                    let middle = (start.x + end.x) / 2
                    path.addCurve(to: end, control1: CGPoint(x: middle, y: start.y), control2: CGPoint(x: middle, y: end.y))
                    let tint = edge?.tint ?? .jade
                    context.stroke(path, with: .color(tint.opacity(active ? 0.95 : 0.55)),
                                   style: StrokeStyle(lineWidth: active ? 2 : 1.35, dash: edge?.tentative == true ? [6, 4] : []))
                }
            }.contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 4).updating($pan) { v, offset, _ in offset = v.translation }
                    .onEnded { v in
                        camera.offset.width += v.translation.width
                        camera.offset.height += v.translation.height
                    })
                .onTapGesture { keyboard = true; camera.focused = nil }
            if let point = points[key] {
                card(graph.center, key: key, center: true, layout: layout, factor: factor)
                    .position(point)
            }
            ForEach(items) { node in
                if let point = points[node.id] {
                    card(node, key: node.id, center: false, layout: layout, factor: factor)
                        .position(point)
                }
            }
        }.coordinateSpace(name: "map")
            .onChange(of: snapshot, initial: true) { _, current in desk.visibleMap = current }
            .clipped()
            .focusable().focused($keyboard).focusEffectDisabled()
            .onMoveCommand { direction in move(direction, from: selected?.id ?? key, layout: layout) }
            .onKeyPress(.return, phases: .down) { event in
                guard let selected else { return .ignored }
                if event.modifiers.contains(.command) || selected.id == key { open(selected) }
                else { explore(selected) }
                return .handled
            }
            .onKeyPress("p") {
                togglePin(selected?.id ?? key, layout: layout)
                return .handled
            }
            .onKeyPress(.escape) { camera.focused = nil; return .handled }
            .simultaneousGesture(MagnifyGesture().updating($pinch) { value, zoom, _ in zoom = value.magnification }
                .onEnded { value in zoom(value.magnification) })
    }

    private func card(_ node: MapGraph.Node?, key: String, center: Bool, layout: MapLayout, factor: CGFloat) -> some View {
        let selected = (camera.focused == nil && center) || camera.focused == key
        let pinned = pins[key] != nil
        let name = node?.title ?? "All work"
        let action = {
            keyboard = true
            guard let node else { camera.focused = nil; return }
            if center { open(node) } else { explore(node) }
        }
        return MapCard(node: node, center: center, selected: selected, pinned: pinned)
            .scaleEffect(factor)
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .gesture(DragGesture(minimumDistance: 5, coordinateSpace: .named("map"))
                .updating($moving) { v, state, _ in state = (key, v.translation) }
                .onEnded { value in
                    guard let start = layout.points[key], factor > 0 else { return }
                    let point = CGPoint(x: start.x + value.translation.width / factor, y: start.y + value.translation.height / factor)
                    pins[key] = layout.confined(point)
                    camera.focused = key
                    keyboard = true
                })
            .contextMenu {
                if let node {
                    if !center { Button("Explore") { explore(node) } }
                    Button("Open") { open(node) }
                    Button("Link…") { desk.panel = .connect(node.ref) }
                    if !center, !node.connections.isEmpty {
                        Button("Why connected?") { camera.focused = key; evidence = true }
                    }
                    Divider()
                }
                Button(pinned ? "Unpin" : "Pin") { togglePin(key, layout: layout) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel((center ? "Open " : "Explore ") + name)
            .accessibilityValue([node?.subtitle, pinned ? "Pinned" : nil, node?.connections.first?.explanation].compactMap { $0 }.joined(separator: " · "))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default) { action() }
            .accessibilityAction(named: Text(pinned ? "Unpin" : "Pin")) { togglePin(key, layout: layout) }
    }

    private func move(_ direction: MoveCommandDirection, from key: String, layout: MapLayout) {
        let delta: (CGFloat, CGFloat)
        switch direction {
        case .up: delta = (0, -1)
        case .down: delta = (0, 1)
        case .left: delta = (-1, 0)
        case .right: delta = (1, 0)
        @unknown default: return
        }
        if let next = layout.next(from: key, dx: delta.0, dy: delta.1) { camera.focused = next }
    }

    private func togglePin(_ key: String, layout: MapLayout) {
        pins[key] = pins[key] == nil ? layout.points[key] : nil
    }

    private func explore(_ node: MapGraph.Node) {
        desk.visit(.map(node.item.id), anchor: node.isPart ? node.ref : nil)
    }

    private func open(_ node: MapGraph.Node) {
        desk.follow(node.ref, in: node.item.record.belongs(to: desk.goal) ? desk.goal : nil)
    }

    @ViewBuilder private func details(_ graph: MapGraph) -> some View {
        let selected = graph.nodes.first { $0.id == camera.focused }
        if let item = selected ?? graph.center {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(mathLabel: item.title).fontWeight(.semibold).lineLimit(1).help(item.title)
                    Spacer()
                    if !item.connections.isEmpty || !graph.nodes.isEmpty || !graph.missing.isEmpty {
                        Button("Connections") { evidence = true }
                    }
                    if desk.attachment == nil, !desk.excludedContext.contains(item.item.id),
                       item.item.kind != .conversation || item.ref.block != nil {
                        Glyph("Attach", "paperclip") { desk.askAbout(item.ref) }
                    }
                    Button("Link…") { desk.panel = .connect(item.ref) }
                    Button("Open") { open(item) }.buttonStyle(.borderedProminent)
                }
                let caption = item.connections.first(where: { $0.category != .component })?.explanation ?? item.detail.nonempty ?? item.subtitle
                if caption.contains("$") {
                    ScrollView { MathPaper(caption, size: 13) }.frame(height: 38)
                } else {
                    Text(caption).font(.callout).foregroundStyle(.secondary).lineLimit(2).frame(height: 38, alignment: .topLeading)
                }
                if let goal = graph.goal, item.item.record.goals.contains(goal) {
                    Importance(item: item.item, goal: goal)
                }
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack {
                Text("Select an object to explore it. Drag to pin. Use arrows and Return to navigate.")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button(camera.all ? "Overview" : "All objects") { camera.all.toggle() }
            }.padding(12)
        }
    }
}
