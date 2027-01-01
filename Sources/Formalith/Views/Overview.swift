import SwiftUI

private struct DashboardQuery: FocusedValueKey {
    typealias Value = String
}

extension FocusedValues {
    var dashboardQuery: String? {
        get { self[DashboardQuery.self] }
        set { self[DashboardQuery.self] = newValue }
    }
}

struct Dashboard: View {
    @EnvironmentObject private var desk: Desk
    @Environment(\.documentSize) private var space
    @State private var goalChoice: UUID?
    @State private var query = ""
    @FocusState private var finding: Bool

    var body: some View {
        let overview = desk.overview
        let featured = overview.featuredGoal(choice: goalChoice, lastOpened: desk.lastOpened)
        let wide = space.width >= 1030
        PaperScroll(maxWidth: 1450) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 22) { heading; Spacer(); DashboardActions() }
                VStack(alignment: .leading, spacing: 14) { heading; DashboardActions() }
            }
            if desk.starting {
                firstSteps
            } else {
                finder(overview)
                if query.nonempty == nil {
                    review
                    if wide {
                        HStack(alignment: .top, spacing: 30) {
                            VStack(alignment: .leading, spacing: 26) {
                                ResumeWork(overview: overview, featured: featured, choice: $goalChoice)
                                NextWork(overview: overview, featured: featured)
                                SubjectTable(overview: overview)
                            }.frame(maxWidth: .infinity)
                            VStack(alignment: .leading, spacing: 27) {
                                lastVisit
                                history(overview)
                                DashboardUsage()
                                bookmarks
                            }.frame(width: min(445, space.width * 0.306))
                        }
                    } else {
                        lastVisit
                        ResumeWork(overview: overview, featured: featured, choice: $goalChoice)
                        NextWork(overview: overview, featured: featured)
                        bookmarks
                        SubjectTable(overview: overview)
                        history(overview)
                        DashboardUsage()
                    }
                }
            }
        }
        .focusedSceneValue(\.dashboardQuery, query)
    }

    private var heading: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(mathLabel: desk.title).serif(28, .semibold).lineLimit(2).help(desk.title)
                .accessibilityAddTraits(.isHeader)
            DevicesButton(host: desk.host)
        }
    }

    private var firstSteps: some View {
        VStack(alignment: .leading, spacing: 28) {
            AgentPane(expanded: true, starting: true).padding(.vertical, 10)
            Divider()
            SectionTitle("Set up this workspace")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 245), spacing: 16, alignment: .topLeading)], spacing: 16) {
                setup("Create a goal", "scope", "Give a question a path, steps and working notes.") { desk.begin(.goal) }
                setup("Add a subject", "folder", "Group work by topic. Add subfields as you go.") { desk.begin(.subject) }
                setup("Try a worked example", "book", "Explore a linked paper, proof and calculation about cosets.") { desk.addExample() }
            }
            Button("Find literature") { desk.visit(.discover) }.buttonStyle(.link)
        }.frame(maxWidth: 1050, alignment: .leading).frame(maxWidth: .infinity)
            .padding(.top, max(0, (space.height - 790) * 0.18))
    }

    private func setup(_ label: String, _ icon: String, _ hint: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Label(label, systemImage: icon).font(.headline).foregroundStyle(Color.jade)
                Text(hint).foregroundStyle(.secondary).multilineTextAlignment(.leading).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading).tableSurface(17).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func finder(_ overview: WorkspaceOverview) -> some View {
        let matches = overview.matches(query)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Find a title or tag", text: $query).textFieldStyle(.plain).focused($finding)
                    .onSubmit {
                        if let first = matches.first { desk.visit(.item(first.id)) }
                        else { desk.panel = .search(query) }
                    }
                    .onExitCommand { query = ""; finding = false }
                if !query.isEmpty { Glyph("Clear", "xmark.circle.fill") { query = "" } }
                Button { desk.panel = .search(query) } label: {
                    HStack(spacing: 8) {
                        if space.width > 540 { Text("Search all text") }
                        Text("⌘K").font(.caption.weight(.medium)).padding(.horizontal, 5).padding(.vertical, 3)
                            .background(Theme.control, in: RoundedRectangle(cornerRadius: 5))
                    }
                }.buttonStyle(.plain).foregroundStyle(Theme.secondary).accessibilityLabel("Search all text")
                if space.width >= 920 {
                    Divider().frame(height: 16)
                    HStack(spacing: 18) {
                        inventory(.library, "Sources", overview)
                        inventory(.notes, "Notes", overview)
                        inventory(.questions, "Exercises", overview)
                        inventory(.conversations, "Chats", overview)
                    }
                }
            }.frame(minHeight: 25).padding(.horizontal, 4)
            if query.nonempty != nil {
                Divider()
                if matches.isEmpty {
                    Text("No matching title or tag. Search all text to look inside your work.").foregroundStyle(.secondary)
                }
                ForEach(matches) { item in
                    EntryRow(item: item, detail: item.kind.label, showDate: true)
                }
            }
        }.tableSurface(10)
    }

    private func inventory(_ collection: CollectionView, _ label: String, _ overview: WorkspaceOverview) -> some View {
        let count = overview.materials.lazy.filter { collection.accepts($0.record) }.count
        return Button { desk.visit(.collection(collection)) } label: {
            HStack(spacing: 5) {
                Text("\(count)").fontWeight(.semibold).monospacedDigit()
                Text(count == 1 ? String(label.dropLast()) : label).foregroundStyle(.secondary)
            }.fixedSize().contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @ViewBuilder private var review: some View {
        if desk.state.reviewCount > 0 {
            Button { desk.visit(.inbox) } label: {
                HStack {
                    Image(systemName: "tray.2").foregroundStyle(Color.rust)
                    Text("\(desk.state.reviewCount) \(desk.state.reviewCount == 1 ? "item needs" : "items need") review")
                    Spacer()
                    Text("Review").foregroundStyle(Color.jade)
                    Image(systemName: "chevron.right").font(.caption)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).tableSurface()
        }
    }

    @ViewBuilder private var lastVisit: some View {
        if let item = desk.continuation {
            Button { desk.resumeLastVisit() } label: {
                HStack(spacing: 13) {
                    Image(systemName: item.kind.symbol).font(.title3).foregroundStyle(Color.jade)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Last opened on this Mac").font(.callout).foregroundStyle(.secondary)
                        Text(mathLabel: item.record.displayTitle).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                    }
                    Spacer()
                    Image(systemName: "arrow.right").foregroundStyle(Color.jade)
                }.tableSurface(16).contentShape(Rectangle())
            }.buttonStyle(.plain).help(item.title)
        }
    }

    @ViewBuilder private var bookmarks: some View {
        let shortcuts = desk.navigation.current.shortcuts
        if !shortcuts.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                SectionTitle("Shortcuts")
                ForEach(shortcuts.prefix(4), id: \.self) { ref in
                    Button { desk.visitShortcut(ref) } label: {
                        Label(desk.state.shortcutName(ref), systemImage: "bookmark").lineLimit(2)
                    }.buttonStyle(.link)
                }
            }
        }
    }

    @ViewBuilder private func history(_ overview: WorkspaceOverview) -> some View {
        let recent = overview.recent.filter { $0.id != desk.lastOpened }.prefix(3)
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SectionTitle("Recently changed")
                    Spacer()
                    Glyph("Search all work", "magnifyingglass") { desk.panel = .search("") }
                }
                ForEach(recent) { item in
                    Button { desk.visit(.item(item.id)) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.kind.symbol).frame(width: 31, height: 31)
                                .foregroundStyle(Theme.secondary).background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(mathLabel: item.record.displayTitle).fontWeight(.medium).lineLimit(2)
                                Text([item.kind.label, item.record.goals.first.flatMap { desk.state.current[$0]?.record.displayTitle }]
                                    .compactMap { $0 }.joined(separator: " · ")).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(item.date, style: .relative).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }.padding(.vertical, 7).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(item.title).contextMenu { ItemMenu(item: item) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct DashboardActions: View {
    @EnvironmentObject private var desk: Desk
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                Button { desk.chooseImport() } label: { Label("Import", systemImage: "square.and.arrow.down") }
                    .buttonStyle(ActionStyle(.plain))
                create
                chat
                workspace
            }.fixedSize()
            VStack(alignment: .leading, spacing: 10) {
                HStack { workspace; chat }
                HStack {
                    create
                    Button("Import…") { desk.chooseImport() }.buttonStyle(ActionStyle(.plain))
                }
            }
        }.font(.callout)
    }

    private var chat: some View {
        Button { desk.newChat(expanded: true) } label: { Label("New chat", systemImage: "square.and.pencil") }
            .buttonStyle(ActionStyle()).help("Start a separate conversation")
    }

    private var workspace: some View {
        Button { desk.workspaceChat() } label: { Label("Ask workspace", systemImage: "bubble.left.and.bubble.right") }
            .buttonStyle(ActionStyle(.primary)).help("Plan and organize this workspace across subjects and goals")
    }

    private var create: some View {
        Menu {
            Button { desk.newSketch() } label: { Label("Sketch", systemImage: "pencil.tip.crop.circle") }
            ForEach([Kind.goal, .subject, .note, .exercise, .source], id: \.self) { kind in
                Button { desk.begin(kind) } label: { Label(kind.label, systemImage: kind.symbol) }
            }
            Divider()
            ForEach([Kind.manuscript, .lean, .notebook, .python, .sage], id: \.self) { kind in
                Button { desk.begin(kind) } label: { Label(kind.label, systemImage: kind.symbol) }
            }
        } label: {
            HStack(spacing: 6) {
                Label("Create", systemImage: "plus")
                Image(systemName: "chevron.down").font(.caption2.weight(.medium))
            }.fontWeight(.medium).padding(.horizontal, 10).frame(height: 30)
                .background(Theme.control, in: RoundedRectangle(cornerRadius: 9))
        }.fixedSize().menuStyle(.borderlessButton).menuIndicator(.hidden).tint(Theme.ink)
    }
}

private struct ResumeWork: View {
    @EnvironmentObject private var desk: Desk
    let overview: WorkspaceOverview
    let featured: Saved?
    @Binding var choice: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                SectionTitle("Current goal")
                Spacer()
                if overview.goals.count > 1 {
                    Menu {
                        ForEach(overview.goals) { goal in
                            Button { choice = goal.id } label: {
                                if goal.id == featured?.id { Label(MathLabel.plain(goal.title), systemImage: "checkmark") }
                                else { Text(mathLabel: goal.title) }
                            }
                        }
                    } label: {
                        Label("Switch goal", systemImage: "arrow.left.arrow.right")
                    }.fixedSize().menuStyle(.borderlessButton).tint(Theme.secondary)
                }
                Button { desk.begin(.goal) } label: { Label("New goal", systemImage: "plus") }.buttonStyle(ActionStyle(.plain))
            }
            if let item = featured, let goal = item.record.content.goal {
                let next = item.resumeStep(in: desk.state)
                VStack(alignment: .leading, spacing: 13) {
                    Button { desk.visit(.item(item.id)) } label: {
                        Text(mathLabel: item.title).serif(21, .semibold).multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }.buttonStyle(.plain)
                    if let step = next {
                        HStack(alignment: .firstTextBaseline, spacing: 9) {
                            if let index = goal.path.firstIndex(where: { $0.id == step.id }) {
                                Text("Step \(index + 1) of \(goal.path.count)").foregroundStyle(Color.jade)
                                    .font(.callout.weight(.medium)).monospacedDigit()
                                Divider().frame(height: 12)
                            }
                            Text(mathLabel: step.title).font(.body.weight(.medium)).fixedSize(horizontal: false, vertical: true)
                        }
                        if !step.reason.isEmpty {
                            Text(step.reason).foregroundStyle(.secondary).lineLimit(3).help(step.reason)
                        }
                    } else if !goal.objective.isEmpty {
                        Text(goal.objective).foregroundStyle(.secondary).lineLimit(3).help(goal.objective)
                    }
                    if let guide = overview.courses[item.id] {
                        Button { desk.visit(.item(item.id)) } label: {
                            Label(guide.summary, systemImage: "list.number")
                                .font(.callout).multilineTextAlignment(.leading)
                        }.buttonStyle(.plain).foregroundStyle(Theme.accent).help("See the course outline and practice questions")
                    }
                    if !goal.path.isEmpty { GoalRoadmap(item: item, goal: goal) }
                    HStack(spacing: 12) {
                        if let step = next {
                            if goal.kind == .course {
                                CourseChatButton(item: item, step: step).buttonStyle(ActionStyle(.primary))
                            } else {
                                Button(step.stage == .revisit ? "Revisit step" : step.stage == .reading ? "Resume step" : "Open next step") {
                                    desk.visit(.item(item.id), anchor: item.reference(block: step.id))
                                }.buttonStyle(ActionStyle(.primary))
                            }
                        } else {
                            Button("Open goal") { desk.visit(.item(item.id)) }.buttonStyle(ActionStyle(.primary))
                        }
                        Button { desk.visit(.map(item.id)) } label: {
                            Label("Roadmap", systemImage: "point.3.connected.trianglepath.dotted")
                        }.buttonStyle(ActionStyle())
                        Spacer()
                        Menu("Add to goal") {
                            Button("Sketch") { desk.newSketch(goal: item.id, origin: next?.source ?? item.ref) }
                            Button("Note") { desk.visit(.item(item.id)); desk.begin(.note) }
                            Button("Exercise") { desk.visit(.item(item.id)); desk.begin(.exercise) }
                            Button("Chat") { desk.visit(.item(item.id)); desk.newChat(expanded: true) }
                        }.fixedSize().menuStyle(.borderlessButton).tint(Theme.secondary)
                    }
                    GoalCompanions(item: item, overview: overview)
                }.frame(maxWidth: .infinity, alignment: .leading).tableSurface(21)
            } else {
                Text("A goal gives a question or project a reading path, conversations and shared material.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if desk.lastOpened == nil, let work = overview.recent.first {
                    Button("Resume " + work.record.displayTitle) { desk.visit(.item(work.id)) }.buttonStyle(.link)
                }
            }
        }
    }
}

struct CollectionPage: View {
    @EnvironmentObject var desk: Desk
    var collection: CollectionView
    @State private var query = ""
    @State private var byName = false
    @State private var allGoals = false
    @State private var grouping = Filing.goal
    @State private var subject: UUID?

    @State private var tag = ""
    @State private var selected: Set<UUID> = []

    private var collectionItems: [Saved] {
        desk.state.all.filter { collection.accepts($0.record) && (allGoals || desk.overview.readings.includes($0, under: desk.goal)) }
    }
    private var filtered: [Saved] {
        let filterIDs = subject.flatMap { id in desk.overview.subjects.first { $0.id == id } }.map { Set($0.items.map(\.id)) }
        let values = collectionItems.filter { item in
            (filterIDs?.contains(item.id) ?? true) && (tag.isEmpty || item.record.tags.contains(tag)) && (query.isEmpty ||
                item.title.localizedCaseInsensitiveContains(query) || item.record.text.localizedCaseInsensitiveContains(query)
                || item.record.tags.joined(separator: " ").localizedCaseInsensitiveContains(query))
        }
        return byName ? values.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending } : values
    }

    var body: some View {
        PaperScroll {
            HStack {
                Text(collection.title).serif(29)
                Spacer()
                if collection == .library {
                    Button("Find literature") { desk.visit(.discover) }
                    Button("Import…") { desk.chooseImport() }.buttonStyle(.borderedProminent)
                } else if collection == .lab {
                    Button("Calculate") { desk.visit(.calculator) }
                }
                if [.notes, .conversations, .runs].contains(collection) {
                    Button("Collect…") { desk.panel = .gather(nil) }
                }
                if !collection.add.isEmpty { NewMenu(kinds: collection.add) }
            }
            HStack {
                TextField("Filter \(collection.title.lowercased())", text: $query).textFieldStyle(.roundedBorder)
                Menu {
                    Toggle("Sort by title", isOn: $byName)
                    if desk.goal != nil { Toggle("All work goals", isOn: $allGoals) }
                    Divider()
                    Picker("Tag", selection: $tag) {
                        Text("All tags").tag("")
                        ForEach(Set(collectionItems.flatMap(\.record.tags)).sorted(), id: \.self) { Text($0) }
                    }
                } label: { Label("View", systemImage: "line.3.horizontal.decrease") }.fixedSize()
            }
            HStack {
                if let goal = desk.goal {
                    Button(allGoals ? "All goals" : desk.state.current[goal]?.record.displayTitle ?? "This goal") {
                        allGoals.toggle()
                    }.buttonStyle(.link).help(allGoals ? "Limit to current goal" : "Show work across goals")
                }
                if !desk.overview.subjects.isEmpty, ![.archive, .runs].contains(collection) {
                    Picker("Subject", selection: $subject) {
                        Text("All subjects").tag(nil as UUID?)
                        ForEach(desk.overview.subjects) { row in
                            Text(String(repeating: "    ", count: min(row.depth, 5)) + row.subject.title).tag(Optional(row.id))
                        }
                    }.labelsHidden().frame(maxWidth: 230)
                }
                Spacer()
                Picker("Group by", selection: $grouping) {
                    ForEach(Filing.allCases, id: \.self) { option in Text(option.rawValue) }
                }.fixedSize()
            }
            if collection == .library && !filtered.isEmpty {
                HStack {
                    Button(selected.isEmpty ? "Select all" : "Clear") { selected = selected.isEmpty ? Set(filtered.map(\.id)) : [] }.buttonStyle(.link)
                    Spacer()
                    Menu("Export citations") {
                        ForEach(Catalog.BibliographyFormat.allCases) { format in
                            Button(format.rawValue) { export(format) }
                        }
                    }.fixedSize().disabled(selected.isEmpty)
                }
            }
            let entries = filtered
            if entries.isEmpty {
                Empty("No \(collection.title.lowercased()) here", query.isEmpty ? "Create or import work, or change the goal filter." : "Try a different title or tag.", symbol: collection.symbol)
            }
            LazyVStack(spacing: 0) {
                let grouped = grouping.groups(entries, in: desk.state, goal: allGoals ? nil : desk.goal,
                                              subject: subject, readings: desk.overview.readings)
                ForEach(grouped) { group in
                    if grouping != .list {
                        SectionTitle(group.name, group.rows.count).padding(.vertical, 11)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(group.rows) { item in
                        HStack {
                            if collection == .library {
                                Toggle(item.title, isOn: Binding(get: { selected.contains(item.id) }, set: { yes in
                                    if yes { selected.insert(item.id) } else { selected.remove(item.id) }
                                })).labelsHidden()
                            }
                            EntryRow(item: item, detail: detail(item), showDate: true)
                        }
                        Divider()
                    }
                }
            }
        }
    }

    private func detail(_ item: Saved) -> String {
        switch item.record.content {
        case .source(let s): return [s.type.rawValue, s.citation, s.access].compactMap(\.nonempty).joined(separator: " · ")
        case .project(let p): return "\(p.language.rawValue) · \(p.root) · \(p.files.count) files"
        case .note(let n): return n.type.rawValue + (n.blocks.count == 1 ? " · 1 section" : " · \(n.blocks.count) sections")
        case .result(let r): return "\(r.action) · \(r.state.rawValue)"
        case .conversation(let c): return c.turns.last?.question ?? "New chat"
        default: return item.record.text.clipped(120)
        }
    }

    private func export(_ format: Catalog.BibliographyFormat) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "references." + format.fileExtension
        guard panel.runModal() == .OK, let url = panel.url else { return }
        desk.attempt {
            let records = collectionItems.filter { selected.contains($0.id) }.map(\.record)
            try Catalog.export(records, as: format).write(to: url, options: .atomic)
            desk.tell("Exported \(records.count) references")
        }
    }
}
