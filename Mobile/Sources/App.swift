import SwiftUI
import UniformTypeIdentifiers

enum Shelf: String, CaseIterable, Identifiable {
    case overview = "Overview", map = "Map", library = "Library", goals = "Goals", notes = "Notes"
    case calculator = "Calculator"
    case projects = "Projects", conversations = "Conversations", results = "Results", workspace = "Workspace"

    var id: Self { self }
    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .map: "point.3.connected.trianglepath.dotted"
        case .calculator: "plus.forwardslash.minus"
        case .library: "books.vertical"
        case .goals: "scope"
        case .notes: "note.text"
        case .projects: "folder"
        case .conversations: "bubble.left.and.bubble.right"
        case .results: "chart.xyaxis.line"
        case .workspace: "externaldrive"
        }
    }

    var kinds: [Kind] {
        switch self {
        case .overview, .map, .workspace, .calculator: []
        case .library: [.source, .subject]
        case .goals: [.goal]
        case .notes: [.note, .annotation, .exercise, .relation]
        case .projects: [.manuscript, .lean, .python, .sage, .notebook]
        case .conversations: [.conversation]
        case .results: [.result, .proposal]
        }
    }

    var empty: String {
        switch self {
        case .library: "Import a paper from Files to read and annotate offline."
        case .goals: "Give your reading or research an objective and a next step."
        case .notes: "Write a mathematical note or annotate a passage from a PDF."
        case .projects: "Open a workspace copy with projects, or create a new project."
        case .conversations: "Saved conversations from your desktop will appear here after a merge."
        case .results: "Saved builds, experiments and proof checks appear here after a merge."
        default: ""
        }
    }

    var create: [Kind] {
        switch self {
        case .library: [.subject]
        case .goals: [.goal]
        case .notes: [.note, .exercise]
        case .projects: [.manuscript, .python, .sage, .notebook, .lean]
        case .conversations: [.conversation]
        default: []
        }
    }
}

struct Page<Content: View>: View {
    var maxWidth: CGFloat = 940
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) { content }
                .frame(maxWidth: maxWidth, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
        }
        .background(Theme.paper.ignoresSafeArea())
        .foregroundStyle(Theme.ink)
    }
}

extension View {
    func primaryActionStyle() -> some View {
        buttonStyle(ActionStyle(.primary))
    }
}

struct Panel<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 13) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 15))
            .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(Theme.border, lineWidth: 1).allowsHitTesting(false) }
    }
}

struct SectionTitle: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(mathLabel: title).font(.title3.weight(.semibold)).fontDesign(.serif)
            .foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
    }
}

struct Subtitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View { Text(mathLabel: text).font(.subheadline).foregroundStyle(Theme.secondary) }
}

struct Glyph: View {
    let name: String

    var body: some View {
        Image(systemName: name)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.accent)
            .frame(width: 37, height: 37)
            .background(Theme.mist, in: RoundedRectangle(cornerRadius: 9))
            .accessibilityHidden(true)
    }
}

enum Destination: Hashable {
    case record(UUID, Reference? = nil)
    case practice(UUID, from: Reference)
    case snapshot(Saved, Reference? = nil)
    case shelf(Shelf)
    case usage
    case map(Reference?, UUID?)
    case choices(InlineLink)
    case related(Saved)
    case history(UUID)
    case edges(root: Reference?, goal: UUID?, query: String, tentative: Bool, all: Bool)
}

@MainActor @Observable
final class ReadingPath {
    var pages = [Destination]() {
        didSet { if pages != oldValue { comparison = nil } }
    }
    private var canCompare = false
    var comparison: Reference?

    func setComparisonWidth(_ wide: Bool) {
        canCompare = wide
        if !wide, let comparison { openFull(comparison) }
    }

    func openFull(_ target: Reference) {
        comparison = nil
        if pages.last != .record(target.record, target) { pages.append(.record(target.record, target)) }
    }

    func follow(_ target: Reference) {
        if canCompare && !pages.isEmpty { comparison = target }
        else { openFull(target) }
    }
    var showNavigator = false
    var searching = false
    var excerpt: ReadingExcerpt?
    var newConversation: RecordDraft?

    func practice(_ id: UUID, from page: Reference) {
        if pages.dropLast().last == .record(id) {
            pages.removeLast()
        } else {
            pages.append(.practice(id, from: page))
        }
    }

    func canReturn(from exercise: UUID, to reading: Reference) -> Bool {
        guard case .practice(let id, let page) = pages.last, id == exercise else { return false }
        return reading.sharesReadingPage(with: page) && reading.quote.isEmpty && reading.region == nil
    }

    func follow(_ link: InlineLink, in state: LibraryState) {
        guard let target = link.resolved else { pages.append(.choices(link)); return }
        let liveExercise = state.current[target.record]?.kind == .exercise &&
            state.current[target.record]?.ref == target &&
            state.conflicts[target.record] == nil && state.waiting[target.record] == nil
        if liveExercise { pages.append(.record(target.record)) }
        else { follow(target) }
    }
}

struct RecordDraft: Identifiable {
    let id = UUID()
    var record: Record
    var base: String?
    var heads: [String]?
    var prefill: String?
}

@main
struct FormalithMobileApp: App {
    @State private var workspace = MobileWorkspace()

    var body: some Scene {
        WindowGroup {
            Workbench()
                .environment(workspace)
                .tint(Theme.accent)
                .task { await workspace.start() }
        }
    }
}

struct Workbench: View {
    @Environment(MobileWorkspace.self) private var workspace
    @Environment(\.scenePhase) private var phase
    @State private var shelf: Shelf? = .overview
    @State private var column: NavigationSplitViewColumn = .detail
    @State private var columns: NavigationSplitViewVisibility = .automatic
    @State private var browsingColumns: NavigationSplitViewVisibility?
    @State private var path = ReadingPath()
    @State private var draft: RecordDraft?
    @State private var createWorkspace = false
    @State private var name = ""
    @State private var picking = false
    @State private var transferAction = Transfer.open

    var body: some View {
        @Bindable var workspace = workspace
        NavigationSplitView(columnVisibility: $columns, preferredCompactColumn: $column) {
            List(selection: $shelf) {
                Section {
                    ForEach(Shelf.allCases.filter { $0 != .workspace }) { shelf in
                        Label(shelf.rawValue, systemImage: shelf.icon).tag(shelf)
                    }
                } header: {
                    Text(workspace.folder?.name ?? "Formalith").font(.headline)
                        .textCase(nil).foregroundStyle(Theme.ink)
                }
                Section {
                    Label(Shelf.workspace.rawValue, systemImage: Shelf.workspace.icon).tag(Shelf.workspace)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.paper)
            .navigationTitle("Formalith")
            .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 280)
        } detail: {
            NavigationStack(path: $path.pages) {
                Group {
                    if workspace.folder == nil {
                        Welcome(newWorkspace: { createWorkspace = true })
                    } else {
                        ShelfPage(shelf: shelf ?? .overview, create: beginRecord, newWorkspace: { createWorkspace = true })
                    }
                }
                .navigationDestination(for: Destination.self) { destination in
                    ReadingPair {
                        switch destination {
                        case .record(let id, let reference):
                            RecordRoute(id: id, reference: reference, edit: { draft = $0 })
                        case .practice(let id, _):
                            RecordRoute(id: id, reference: nil, edit: { draft = $0 })
                        case .snapshot(let saved, let reference):
                            EntryDetail(saved: saved, anchor: reference, isHistory: true, edit: { _ in })
                        case .map(let ref, let goal):
                            MobileMap(root: ref, goal: goal)
                        case .choices(let link):
                            CitationChoices(link: link)
                        case .history(let id):
                            HistoryPage(id: id)
                        case .related(let saved):
                            StudyLinks(saved: saved)
                        case .edges(let root, let goal, let query, let tentative, let all):
                            MapConnections(graph: MapGraph(state: workspace.state, root: root?.record, anchor: root,
                                                           goal: goal, query: query, tentative: tentative, all: all))
                        case .usage:
                            if let report = workspace.usage {
                                MobileUsageDetails(report: report, period: UsageWindow.recent(report.entries).period)
                            }
                        case .shelf(let shelf):
                            ShelfPage(shelf: shelf, create: beginRecord, newWorkspace: { createWorkspace = true })
                        }
                    }
                }
            }
        }
        .onChange(of: path.pages) { _, destinations in
            let reading = destinations.contains { route in
                switch route {
                case .shelf: false
                default: true
                }
            }
            if reading, browsingColumns == nil {
                browsingColumns = columns
                columns = .detailOnly
            } else if !reading, let browsingColumns {
                columns = browsingColumns
                self.browsingColumns = nil
            }
        }
        .onChange(of: shelf) { _, _ in path.pages.removeAll() }
        .onChange(of: workspace.folder?.id) { _, _ in
            shelf = .overview
            column = .detail
            path.pages.removeAll()
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if args.contains("--formalith-demo"), let item = workspace.state.records(.note).first {
                switch args.last {
                case "--formalith-usage": path.pages = [.usage]
                case "--formalith-settings": shelf = .workspace
                case "--formalith-roadmap":
                    if let goal = workspace.overview.goals.first { path.pages = [.map(goal.ref, goal.id)] }
                case "--formalith-open-subject":
                    if let field = workspace.state.records(.subject).first { path.pages = [.record(field.id)] }
                case "--formalith-open-notebook":
                    if let book = workspace.state.records(.notebook).first { path.pages = [.record(book.id)] }
                case "--formalith-calculator-review", "--formalith-shelf-calculator": shelf = .calculator
                case "--formalith-new-chat", "--formalith-plan-chat": beginRecord(.conversation)
                case "--formalith-chat", "--formalith-beside":
                    if let chat = workspace.state.records(.conversation).first { path.pages = [.record(chat.id)] }
                case "--formalith-compose", "--formalith-symbol", "--formalith-plan-ask", "--formalith-ink-question":
                    let passage = item.record.content.note?.blocks.prefix(3).map(\.markdown).joined(separator: "\n\n") ?? item.record.text
                    path.excerpt = ReadingExcerpt(item, text: passage)
                default: break
                }
            }
            #endif
        }
        .onChange(of: phase) { _, value in
            if value == .background { workspace.link.suspend() }
            if value == .active { workspace.link.resume() }
            if value == .active, workspace.folder != nil, !workspace.busy {
                Task { _ = await workspace.run { try await workspace.disk.refresh() } }
            }
        }
        .onChange(of: workspace.transfer) { _, action in
            guard let action else { return }
            transferAction = action
            workspace.transfer = nil
            picking = true
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: transferAction.isSource ? [.pdf] : [.folder]) { response in
            switch response {
            case .success(let url): workspace.perform(transferAction, url: url)
            case .failure(let error): workspace.alert = error.localizedDescription
            }
        }
        .sheet(isPresented: $workspace.showingPlan) { PlanSettings().environment(workspace) }
        .sheet(isPresented: $workspace.showingDevices) { PairMac(fromHome: true).environment(workspace) }
        .fullScreenCover(item: $workspace.drawing) { draft in
            MobileSketchPad(draft: draft, label: "Save") { saved in
                workspace.drawing = nil
                if let saved, draft.base == nil { path.pages.append(.record(saved.id)) }
            }.environment(workspace)
        }
        .fullScreenCover(item: $path.excerpt) { AskOnMac(excerpt: $0) }
        .fullScreenCover(item: $path.newConversation) { ChatDraft(draft: $0) }
        .sheet(isPresented: $path.showNavigator) {
            JumpList { destination in
                path.showNavigator = false
                if case .shelf(let target) = destination, target == .overview || path.pages.isEmpty {
                    shelf = target
                    column = .detail
                    path.pages.removeAll()
                } else if path.pages.last != destination {
                    path.pages.append(destination)
                }
            }
        }
        .sheet(item: $draft) { EditRecord(draft: $0).environment(workspace) }
        .alert("New workspace", isPresented: $createWorkspace) {
            TextField("Workspace name", text: $name)
            Button("Create") {
                let chosen = name.nonempty ?? "Research"
                name = ""
                Task { _ = await workspace.run { try await workspace.disk.create(chosen) } }
            }
            Button("Cancel", role: .cancel) { name = "" }
        } message: {
            Text("The workspace is saved on this device and can be copied through Files.")
        }
        .alert("Formalith", isPresented: Binding(get: { workspace.alert != nil }, set: { if !$0 { workspace.alert = nil } })) {
            Button("OK") { workspace.alert = nil }
        } message: {
            Text(workspace.alert ?? "")
        }
        .overlay(alignment: .bottom) {
            if workspace.busy || workspace.notice != nil {
                HStack(spacing: 10) {
                    if workspace.busy { ProgressView().tint(Theme.accent) }
                    else { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent) }
                    Text(workspace.busy ? "Updating workspace…" : workspace.notice ?? "")
                        .font(.subheadline.weight(.medium))
                }
                .padding(.horizontal, 18).padding(.vertical, 12)
                .background(.regularMaterial, in: Capsule())
                .padding()
                .allowsHitTesting(false)
                .task(id: workspace.notice) {
                    guard let notice = workspace.notice else { return }
                    try? await Task.sleep(for: .seconds(3))
                    if !Task.isCancelled, workspace.notice == notice { workspace.notice = nil }
                }
            }
        }
        .environment(path)
    }

    private func beginRecord(_ kind: Kind, goal: UUID? = nil) {
        do {
            let record = try Record.make(kind: kind, title: "", goal: goal)
            if kind == .conversation { path.newConversation = RecordDraft(record: record) }
            else { draft = RecordDraft(record: record) }
        } catch {
            workspace.alert = error.localizedDescription
        }
    }
}

struct Welcome: View {
    @Environment(MobileWorkspace.self) private var workspace
    let newWorkspace: () -> Void

    var body: some View {
        Page(maxWidth: 680) {
            HStack(spacing: 12) {
                Brand(size: 44)
                Text("Formalith").font(.title2.weight(.semibold)).fontDesign(.serif)
            }
            VStack(alignment: .leading, spacing: 12) {
                Text("Your mathematics workspace")
                    .font(.system(.largeTitle, design: .serif, weight: .regular))
                    .accessibilityAddTraits(.isHeader)
                Subtitle("Read papers, collect ideas, and take your work with you.")
            }
            Panel {
                Button { workspace.showingDevices = true } label: {
                    Label(workspace.link.status, systemImage: "desktopcomputer")
                }.primaryActionStyle()
                Subtitle("Open a workspace from your Mac. Read and edit it here even when your Mac is asleep.")
                Divider()
                Button(action: newWorkspace) { Label("Create on this device", systemImage: "plus") }
                    .buttonStyle(.bordered)
                Button { workspace.transfer = .open } label: { Label("Open a workspace copy", systemImage: "folder") }
                    .buttonStyle(.bordered)
            }
            Panel {
                PlanConnection()
                Subtitle("Ask about a passage or drawing while your Mac is offline.")
            }
            Button {
                Task { _ = await workspace.run { try await workspace.disk.makeDemo() } }
            } label: {
                Label("Explore the sample workspace", systemImage: "book")
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}
