import SwiftUI

struct ShelfPage: View {
    @Environment(MobileWorkspace.self) private var workspace
    let shelf: Shelf
    let create: (Kind, UUID?) -> Void
    let newWorkspace: () -> Void
    @AppStorage("dictation.cleanup") private var clean = true
    @AppStorage("editor.local") private var localCode = true
    @AppStorage("ink.grid") private var grid = true
    @AppStorage("learning.directions") private var directions = true
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var query = ""
    @State private var filter: Kind?

    var body: some View {
        Group {
            switch shelf {
            case .overview: overview
            case .map: MobileMap(root: nil, goal: nil)
            case .workspace: settings
            case .calculator: MobileCalculator().id(workspace.folder?.id)
            default:
                index
                    .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search " + shelf.rawValue.lowercased())
            }
        }
        .navigationTitle(shelf.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if shelf != .map { JumpButton(title: shelf.rawValue) }
            if !shelf.create.isEmpty || shelf == .overview {
                ToolbarItem(placement: .primaryAction) { createMenu }
            }
        }
        .onChange(of: shelf) { _, _ in query = ""; filter = nil }
    }

    private var createMenu: some View {
        Menu {
            if shelf == .library || shelf == .overview {
                Button("Import PDF", systemImage: "doc.badge.plus") { workspace.transfer = .source }
            }
            if shelf == .notes || shelf == .overview {
                Button("New drawing", systemImage: "pencil.tip") { workspace.drawing = workspace.newDrawing() }
            }
            ForEach(shelf == .overview ? [.note, .goal, .manuscript] : shelf.create, id: \.self) { kind in
                Button("New " + kind.label, systemImage: kind.glyph) { create(kind, nil) }
            }
        } label: {
            Label("Create", systemImage: "plus")
        }
        .disabled(workspace.busy)
    }

    private var overview: some View {
        Page {
            VStack(alignment: .leading, spacing: 10) {
                Label("On this device", systemImage: "externaldrive.fill")
                    .font(.footnote.weight(.semibold)).foregroundStyle(Theme.seafoam)
                Text(workspace.folder?.name ?? "Formalith")
                    .font(.system(.title, design: .serif, weight: .regular))
                    .foregroundStyle(Theme.cream).accessibilityAddTraits(.isHeader)
                NavigationLink(value: Destination.map(nil, nil)) {
                    Label("Map", systemImage: "point.3.connected.trianglepath.dotted")
                        .font(.headline).foregroundStyle(Theme.cream)
                        .padding(.horizontal, 16).frame(minHeight: 44)
                        .background(.white.opacity(0.12), in: Capsule())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(alignment: .trailing) {
                GeometryReader { proxy in
                    let width = proxy.size.width
                    Path { line in
                        let step = 26.0
                        for offset in stride(from: 0.0, through: width * 0.43, by: step) {
                            let x = width - offset
                            line.move(to: CGPoint(x: x, y: 0))
                            line.addLine(to: CGPoint(x: x + 75, y: proxy.size.height))
                        }
                        for offset in stride(from: 22.0, through: proxy.size.height, by: step) {
                            line.move(to: CGPoint(x: width * 0.61 + offset / 2, y: offset))
                            line.addLine(to: CGPoint(x: width, y: offset))
                        }
                    }
                    .stroke(Color.white.opacity(0.18), lineWidth: 0.7)
                }
                .accessibilityHidden(true)
            }
            .background(Theme.navy, in: RoundedRectangle(cornerRadius: 18))
            .clipShape(RoundedRectangle(cornerRadius: 18))

            VStack(alignment: .leading, spacing: 12) {
                SectionTitle("Continue reading")
                let recent = workspace.continuing
                if recent.isEmpty {
                    Panel {
                        Text("Start with a paper or a blank note.").font(.body)
                        Button("Import a PDF", systemImage: "doc.badge.plus") { workspace.transfer = .source }
                            .primaryActionStyle()
                        Button("New note", systemImage: "note.text") { create(.note, nil) }
                            .buttonStyle(.bordered)
                    }
                } else {
                    rows(recent)
                }
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 169), spacing: 12)], alignment: .leading, spacing: 12) {
                ForEach([Shelf.library, .goals, .notes, .projects, .conversations, .results, .workspace]) { entry in
                    NavigationLink(value: Destination.shelf(entry)) {
                        Label(entry.rawValue, systemImage: entry.icon)
                            .font(.subheadline.weight(.medium)).foregroundStyle(Theme.accent)
                            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                            .padding(.horizontal, 12)
                            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
            }

            if let usage = workspace.usage, usage.workspace.requests > 0 {
                MobileUsage(report: usage)
            }

            if !workspace.state.conflicts.isEmpty || !workspace.state.pending.isEmpty || !workspace.state.reviewSteps.isEmpty {
                NavigationLink(value: Destination.shelf(.workspace)) {
                    Label("Review workspace changes", systemImage: "tray.full")
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var index: some View {
        Page {
            if shelf.kinds.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterButton("All", kind: nil)
                        ForEach(shelf.kinds, id: \.self) { kind in filterButton(kind.label, kind: kind) }
                    }
                }
            }

            let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
            let matches = workspace.state.active.filter { item in
                guard filter.map({ item.kind == $0 }) ?? shelf.kinds.contains(item.kind) else { return false }
                let haystack = ([item.title, item.record.text] + item.record.tags).joined(separator: " ")
                return terms.allSatisfy { haystack.localizedStandardContains($0) }
            }
            if matches.isEmpty {
                Panel {
                    SectionTitle(terms.isEmpty ? "No " + shelf.rawValue.lowercased() + " yet" : "No results")
                    Subtitle(terms.isEmpty ? shelf.empty : "Try a different title, keyword or tag.")
                    if terms.isEmpty && shelf == .library {
                        Button("Import a PDF", systemImage: "plus") { workspace.transfer = .source }
                            .primaryActionStyle()
                    }
                }
            } else {
                rows(matches)
            }
        }
    }

    private var settings: some View {
        GeometryReader { size in
            let columns = size.size.width >= 810 && !textSize.isAccessibilitySize
                ? AnyLayout(HStackLayout(alignment: .top, spacing: 24))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
            Page(maxWidth: 1200) {
                columns { devicesAndSync }
                reviewChanges
            }
        }
    }

    @ViewBuilder private var devicesAndSync: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let usage = workspace.usage, usage.workspace.requests > 0 {
                MobileUsage(report: usage)
            }
            SectionTitle("Reading and writing")
            Panel {
                Toggle("Offer three next questions under replies", isOn: $directions)
                Toggle("Local code completions", isOn: $localCode)
                Toggle("Dot grid for new sketches", isOn: $grid)
                Toggle("Clean up dictation before inserting", isOn: $clean)
            }
            SectionTitle("On this device")
            Panel {
                ForEach(workspace.folders) { folder in
                    Button {
                        Task { _ = await workspace.run { try await workspace.disk.open(folder.id) } }
                    } label: {
                        HStack {
                            Label(folder.name, systemImage: "externaldrive")
                            Spacer()
                            if folder == workspace.folder { Image(systemName: "checkmark.circle.fill") }
                        }
                    }
                    .disabled(workspace.busy)
                }
                Divider()
                Button("Create a workspace", systemImage: "plus", action: newWorkspace)
            }
        }
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Chat and devices")
            Panel { PlanConnection() }
            SectionTitle("Mac connection")
            Panel {
                Button(workspace.link.status, systemImage: "desktopcomputer") { workspace.showingDevices = true }
                if workspace.link.paired {
                    Subtitle(workspace.link.problem ?? "Open or create workspaces on the host Mac. Saved edits sync automatically.")
                } else {
                    Subtitle("Pair once to work from your Mac. You don’t need a shared folder.")
                }
            }
            if workspace.nearbySession != nil {
                Button("Forget Mac pairing code") { workspace.nearbySession = nil }
            }
            SectionTitle(workspace.fromMac ? "Sync this workspace" : "Folder sync")
            Panel {
                if workspace.fromMac {
                    if let date = workspace.link.lastExchange {
                        Text("Last connection " + date.formatted(date: .abbreviated, time: .shortened)).font(.subheadline)
                    }
                    Button("Sync now", systemImage: "arrow.triangle.2.circlepath") {
                        guard let id = workspace.folder?.id else { return }
                        Task {
                            do { try await workspace.link.sync(id) } catch { workspace.alert = error.localizedDescription }
                        }
                    }.disabled(!workspace.link.connected || !workspace.link.syncing.isEmpty)
                } else if workspace.linked, let id = workspace.folder?.id {
                    Text(workspace.syncStatus).font(.subheadline)
                    HStack {
                        Button("Sync now", systemImage: "arrow.triangle.2.circlepath") { workspace.syncNow() }
                        Button("Disconnect", systemImage: "link.badge.minus") {
                            Task { _ = await workspace.run { try await workspace.disk.disconnect(id) } }
                        }
                    }.disabled(workspace.busy || workspace.syncing)
                    Subtitle("Checks for changes when you open the app and after saves. Disconnecting keeps both copies.")
                } else {
                    Text("Choose the shared copy you open on your Mac or other device. All workspace records, including chats and drawings, will merge both ways after saving and when you return to the app.")
                        .font(.subheadline)
                    Button("Link a sync folder…", systemImage: "link") { workspace.transfer = .link }.disabled(workspace.busy)
                    Subtitle("If there’s no matching copy yet, export one first.")
                }
            }
            SectionTitle("Workspace transfer")
            Panel {
                ForEach([Transfer.open, .receive, .send]) { action in
                    Button(action.rawValue, systemImage: action == .send ? "square.and.arrow.up" : "folder") {
                        workspace.transfer = action
                    }
                }
                Subtitle("Open to switch or add a copy. Merge to bring in changes from this workspace. Export to publish a copy, or update one in the same folder.")
            }
        }
    }

    @ViewBuilder private var reviewChanges: some View {
        if !workspace.state.conflicts.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle("Conflicting changes")
                Panel {
                    ForEach(workspace.state.conflicts.keys.sorted(by: { $0.uuidString < $1.uuidString }), id: \.self) { id in
                        NavigationLink(value: Destination.record(id)) {
                            Label(MathLabel.plain(workspace.state.conflicts[id]?.first?.title ?? "Record"), systemImage: "arrow.triangle.branch")
                        }
                    }
                }
            }
        }
        if !workspace.state.reviewSteps.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle("Premise reviews")
                Panel {
                    ForEach(workspace.state.reviewSteps) { step in
                        NavigationLink(value: Destination.record(step.note)) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(mathLabel: workspace.state.current[step.note]?.title ?? "Note")
                                Subtitle(step.reason)
                            }
                        }
                    }
                }
            }
        }
        if !workspace.state.pending.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle("Incomplete files")
                Panel {
                    ForEach(Array(workspace.state.pending.enumerated()), id: \.offset) { _, message in
                        Text(message).font(.callout).textSelection(.enabled)
                    }
                }
            }
        }
        Button("Refresh workspace", systemImage: "arrow.clockwise") {
            Task { _ = await workspace.run { try await workspace.disk.refresh() } }
        }.buttonStyle(.bordered)
    }

    private func filterButton(_ title: String, kind: Kind?) -> some View {
        Button {
            filter = kind
        } label: {
            Text(mathLabel: title).font(.subheadline.weight(.medium))
                .padding(.horizontal, 13).padding(.vertical, 8)
                .foregroundStyle(filter == kind ? Theme.onAccent : Theme.accent)
                .background(filter == kind ? Theme.accent : Theme.mist, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(filter == kind ? .isSelected : [])
    }

    private func rows(_ items: [Saved]) -> some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                NavigationLink(value: Destination.record(item.id)) { EntryRow(saved: item) }
                    .buttonStyle(.plain)
                if item.id != items.last?.id { Divider().padding(.leading, 62) }
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 15))
        .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(Theme.border).allowsHitTesting(false) }
    }
}

struct EntryRow: View {
    let saved: Saved
    var detail: String? = nil

    var body: some View {
        HStack(spacing: 12) {
            Glyph(name: saved.kind.glyph)
            VStack(alignment: .leading, spacing: 4) {
                Text(mathLabel: saved.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Text(mathLabel: detail ?? descriptor).font(.footnote).foregroundStyle(Theme.secondary).lineLimit(2)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Theme.secondary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var descriptor: String {
        switch saved.record.content {
        case .source(let source):
            return [source.type.rawValue, source.citation.nonempty, source.pages > 0 ? "\(source.pages) pp." : nil]
                .compactMap { $0 }.joined(separator: " · ")
        case .goal(let goal):
            if let step = goal.resumeStep { return step.stage.rawValue + " · " + step.title }
            return [goal.kind.rawValue, goal.grouping.nonempty].compactMap { $0 }.joined(separator: " · ")
        case .note(let note): return note.type.rawValue + " note"
        case .result(let result): return result.action + " · " + result.state.rawValue.capitalized
        case .conversation(let chat):
            if let turn = chat.turns.last {
                if chat.turns.count == 1 { return turn.mode.rawValue + " · " + turn.date.formatted(date: .abbreviated, time: .shortened) }
                return turn.question.clipped(120)
            }
            return chat.origin?.quote.nonempty?.clipped(120) ?? "Saved exploration"
        default: return saved.kind.label
        }
    }
}

struct CostDisclosure: View {
    let value: UsageTotals
    var title: String?
    var saved = true

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                Text("Input \(count(value.input)) · output \(count(value.output))")
                Text("Cached \(count(value.cached)) · writes \(count(value.writes)) · reasoning \(count(value.reasoning))")
                Text("Requests \(value.requests) · tool calls \(value.tools) · retries \(value.retries)")
                if saved { Text("Saved chats in this copy. Quick answers and background suggestions stay on the Mac.") }
                Text("Standard API estimates in USD as of \(StandardRates.date). Actual charges unavailable. A dash means the provider gave no count.")
                if value.estimatedSplits > 0 {
                    Text("For missing splits the estimate assumes uncached input.")
                }
                if value.unpriced > 0 { Text("Some requests have no reported usage or known price.") }
            }.font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title ?? value.summary).fontWeight(.medium)
                if title == nil { Text(value.splitLabel).foregroundStyle(.secondary) }
            }.font(.footnote.monospacedDigit())
        }.tint(Theme.accent)
    }

    private func count(_ count: Int64?) -> String { count?.formatted() ?? "—" }
}
