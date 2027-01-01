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
    @State private var grouping: Filing?
    private var filing: Filing { grouping ?? (shelf == .goals ? .subject : .goal) }

    var body: some View {
        Group {
            switch shelf {
            case .overview: WorkspaceHome(create: create).id(workspace.folder?.id)
            case .map: MobileMap(root: nil, goal: nil)
            case .workspace: settings
            case .calculator: MobileCalculator().id(workspace.folder?.id)
            default:
                index
                    .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search " + shelf.title.lowercased())
            }
        }
        .navigationTitle(shelf.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if shelf != .map { JumpButton(title: shelf.title) }
            if !shelf.create.isEmpty || shelf == .library || shelf == .overview {
                ToolbarItem(placement: .primaryAction) { createMenu }
            }
        }
        .onChange(of: shelf) { _, _ in query = ""; filter = nil; grouping = nil }
    }

    private var createMenu: some View {
        Menu {
            if shelf == .library || shelf == .overview {
                Button("Import source", systemImage: "doc.badge.plus") { workspace.transfer = .source }
            }
            if shelf == .overview || shelf == .notes {
                Button("New sketch", systemImage: "pencil.tip.crop.circle") { workspace.drawing = workspace.newDrawing() }
            }
            ForEach(shelf == .overview ? [.conversation, .note, .goal, .subject, .exercise, .manuscript] : shelf.create, id: \.self) { kind in
                Button("New " + kind.label, systemImage: kind.glyph) { create(kind, nil) }
            }
        } label: {
            Label("Create", systemImage: "plus")
        }
        .disabled(workspace.busy)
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
                if terms.isEmpty { return true }
                let haystack = ([item.title, item.record.text] + item.record.tags).joined(separator: " ")
                return terms.allSatisfy { haystack.localizedStandardContains($0) }
            }
            if matches.isEmpty {
                Panel {
                    SectionTitle(terms.isEmpty ? "No " + shelf.title.lowercased() + " yet" : "No results")
                    Subtitle(terms.isEmpty ? shelf.empty : "Try a different title, keyword or tag.")
                    if terms.isEmpty && shelf == .library {
                        Button("Import a source", systemImage: "plus") { workspace.transfer = .source }
                            .primaryActionStyle()
                    }
                }
            } else if shelf == .subjects {
                let ids = Set(matches.map(\.id))
                Subtitle("Subjects group related goals and material. Open one to see its subfields.")
                VStack(spacing: 0) {
                    ForEach(workspace.overview.subjects.filter { ids.contains($0.id) }) { row in
                        NavigationLink(value: Destination.record(row.id)) {
                            EntryRow(saved: row.subject, detail: row.shortSummary.nonempty ?? "No materials yet")
                                .padding(.leading, CGFloat(min(row.depth, 4)) * 15)
                        }.buttonStyle(.plain)
                    }
                }.background(Theme.card, in: RoundedRectangle(cornerRadius: 15))
            } else {
                if shelf == .goals { Subtitle("Choose a goal to resume its reading path and see related work.") }
                let groups = filing.groups(matches, in: workspace.state, readings: workspace.overview.readings)
                HStack {
                    Text("\(matches.count.formatted()) \(matches.count == 1 ? matches[0].kind.label.lowercased() : shelf.title.lowercased())")
                        .font(.subheadline).foregroundStyle(Theme.secondary)
                    Spacer()
                    Menu {
                        Picker("Group by", selection: Binding(get: { filing }, set: { grouping = $0 })) {
                            ForEach(Filing.allCases.filter { shelf != .goals || $0 != .goal }, id: \.self) { option in
                                Text(option.rawValue).tag(option)
                            }
                        }
                    } label: {
                        Label(filing == .list ? "Group by" : "By " + filing.rawValue.lowercased(), systemImage: "line.3.horizontal.decrease")
                            .font(.subheadline.weight(.medium)).frame(minHeight: 36)
                    }
                }
                ForEach(groups) { group in
                    if filing != .list { SectionTitle(group.name) }
                    rows(group.rows)
                }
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
