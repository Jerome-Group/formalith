import SwiftUI

struct WorkspaceHome: View {
    @Environment(MobileWorkspace.self) private var workspace
    @Environment(ReadingPath.self) private var path
    @Environment(\.dynamicTypeSize) private var textSize
    let create: (Kind, UUID?) -> Void
    @State private var choice: UUID?
    @State private var showAll = false

    private var overview: WorkspaceOverview { workspace.overview }
    private var lastOpened: Saved? {
        workspace.recent.compactMap { workspace.state.current[$0] }.first {
            !$0.record.archived && workspace.state.conflicts[$0.id] == nil && workspace.state.waiting[$0.id] == nil
        }
    }
    private var featured: Saved? { overview.featuredGoal(choice: choice, lastOpened: lastOpened?.id) }

    var body: some View {
        GeometryReader { size in
            let wide = size.size.width >= 780 && !textSize.isAccessibilitySize
            Page(maxWidth: 1240) {
                if wide {
                    HStack(alignment: .center, spacing: 12) {
                        heading
                        quickActions.frame(maxWidth: 420)
                    }
                } else {
                    heading
                    quickActions
                }
                review
                if wide {
                    HStack(alignment: .top, spacing: 21) {
                        VStack(alignment: .leading, spacing: 20) {
                            focus
                            nextSteps
                            subjects
                        }.frame(maxWidth: .infinity)
                        VStack(alignment: .leading, spacing: 20) {
                            resume
                            recent
                            usage
                            explore
                        }.frame(width: min(390, size.size.width * 0.353))
                    }
                } else {
                    resume
                    focus
                    nextSteps
                    subjects
                    recent
                    usage
                    explore
                }
            }
            .refreshable { _ = await workspace.run { try await workspace.disk.refresh() } }
        }
    }

    private var heading: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 5) {
                Text(workspace.folder?.name ?? "Formalith").font(.system(.title, design: .serif, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                if workspace.linked {
                    NavigationLink(value: Destination.shelf(.workspace)) {
                        Label(workspace.syncing ? "Syncing" : "Linked folder", systemImage: "arrow.triangle.2.circlepath").font(.subheadline)
                    }
                } else {
                    Button { workspace.showingDevices = true } label: {
                        Label(workspace.fromMac ? workspace.link.status : (workspace.link.paired ? "Workspaces on Mac" : "Connect to Mac"),
                              systemImage: "desktopcomputer").font(.subheadline)
                    }
                }
            }
            Spacer(minLength: 5)
            Button { path.searching = true; path.showNavigator = true } label: {
                Image(systemName: "magnifyingglass").frame(width: 44, height: 44)
                    .foregroundStyle(Theme.ink).background(Theme.control, in: Circle())
            }.accessibilityLabel("Search all work and switch workspaces")
        }
    }

    private var quickActions: some View {
        VStack(spacing: 2) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: textSize.isAccessibilitySize ? 2 : 4), spacing: 4) {
                quick("New chat", "square.and.pencil") { create(.conversation, nil) }
                quick("Note", "note.text.badge.plus") { create(.note, nil) }
                quick("Sketch", "pencil.tip.crop.circle") { workspace.drawing = workspace.newDrawing() }
                quick("Import", "square.and.arrow.down") { workspace.transfer = .source }
            }
            Divider().padding(.horizontal, 10)
            Button {
                if let existing = workspace.state.records(.conversation).first(where: { $0.record.content.conversation?.workspace == true }) {
                    path.pages.append(.record(existing.id))
                } else {
                    let chat = Record(title: "Workspace chat", content: .conversation(Dialogue(workspace: true)))
                    path.newConversation = RecordDraft(record: chat)
                }
            } label: {
                HStack {
                    Label("Workspace chat", systemImage: "bubble.left.and.text.bubble.right")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Image(systemName: "arrow.right").font(.subheadline)
                }
                .padding(.horizontal, 13).frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(Theme.accent)
            .accessibilityIdentifier("home-workspace-chat")
            .accessibilityHint("Ask about this workspace or organize its contents")
        }
        .padding(4).background(Theme.card, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Theme.border).allowsHitTesting(false))
        .disabled(workspace.busy)
    }

    private func quick(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.body.weight(.medium)).foregroundStyle(Theme.accent)
                Text(mathLabel: title).font(.footnote.weight(.medium)).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 55).padding(.vertical, 2).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @ViewBuilder private var review: some View {
        if !workspace.state.conflicts.isEmpty || !workspace.state.pending.isEmpty || !workspace.state.reviewSteps.isEmpty {
            NavigationLink(value: Destination.shelf(.workspace)) {
                Label("Review workspace changes", systemImage: "tray.full").frame(maxWidth: .infinity, minHeight: 35)
            }.buttonStyle(.bordered)
        }
        if workspace.linked, !workspace.syncing, workspace.syncStatus.hasPrefix("Saved locally.") {
            NavigationLink(value: Destination.shelf(.workspace)) {
                Label(workspace.syncStatus, systemImage: "exclamationmark.icloud").font(.subheadline)
            }
        }
    }

    @ViewBuilder private var resume: some View {
        if let item = lastOpened {
            NavigationLink(value: Destination.record(item.id)) {
                HStack(spacing: 13) {
                    Image(systemName: item.kind.glyph).foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Subtitle("Last opened here")
                        Text(mathLabel: item.record.displayTitle).font(.headline).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Image(systemName: "arrow.right").foregroundStyle(Theme.accent)
                }.frame(minHeight: 48).padding(13).background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
            }.buttonStyle(.plain)
        }
    }

    @ViewBuilder private var focus: some View {
        if let item = featured, let goal = item.record.content.goal {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("Current goal", systemImage: "scope").font(.subheadline.weight(.semibold))
                    Spacer()
                    if overview.goals.count > 1 {
                        Menu("Switch") {
                            ForEach(overview.goals) { goal in Button(MathLabel.plain(goal.title)) { choice = goal.id } }
                            Divider()
                            Button("New goal", systemImage: "plus") { create(.goal, nil) }
                        }.font(.subheadline)
                    } else {
                        Button("New goal", systemImage: "plus") { create(.goal, nil) }.font(.subheadline)
                    }
                }.foregroundStyle(Theme.accent)
                NavigationLink(value: Destination.record(item.id)) {
                    Text(mathLabel: item.title).font(.system(.title3, design: .serif, weight: .semibold))
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }.buttonStyle(.plain)
                if let step = item.resumeStep(in: workspace.state), let index = goal.path.firstIndex(where: { $0.id == step.id }) {
                    if goal.path.count <= 18 {
                        HStack(spacing: 4) {
                            ForEach(goal.path) { goalStep in
                                Capsule().fill(segment(goalStep, current: step)).frame(height: 4)
                            }
                        }.accessibilityHidden(true)
                    }
                    let label = overview.courses[item.id]?.current?.label ?? step.stage.rawValue
                    let status = "Step \(index + 1) of \(goal.path.count) · \(label)"
                    NavigationLink(value: Destination.map(item.ref, item.id)) {
                        HStack(spacing: 6) {
                            Text(status).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            ViewThatFits(in: .horizontal) {
                                Label("Roadmap", systemImage: Shelf.map.icon).fixedSize()
                                Image(systemName: Shelf.map.icon)
                            }
                        }
                        .font(.subheadline.weight(.medium)).foregroundStyle(Theme.accent)
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).padding(.vertical, -7)
                    .accessibilityLabel("Roadmap").accessibilityValue(status)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(mathLabel: step.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                        if let why = step.reason.nonempty {
                            Text(why).font(.subheadline).foregroundStyle(Theme.secondary).lineSpacing(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 13) { goalActions(item, goal) }.fixedSize()
                    HStack(spacing: 8) { goalActions(item, goal, short: true) }.fixedSize()
                    VStack(alignment: .leading, spacing: 8) { goalActions(item, goal) }
                }
                if let guide = overview.courses[item.id] {
                    NavigationLink(value: Destination.record(item.id)) {
                        Label(guide.summary, systemImage: "list.number")
                            .font(.subheadline).multilineTextAlignment(.leading)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }.accessibilityHint("Open the course outline").accessibilityIdentifier("course-outline")
                }
                let course = overview.courses[item.id] != nil
                let links = overview.companions(of: item, in: workspace.state).filter { !course || $0.item.kind != .conversation }
                if !links.isEmpty {
                    Divider()
                    VStack(spacing: 0) {
                        ForEach(links) { link in
                            NavigationLink(value: Destination.record(link.item.id, link.target)) {
                                HStack(spacing: 10) {
                                    Image(systemName: link.item.kind.glyph).foregroundStyle(Theme.accent).frame(width: 20)
                                    Text(mathLabel: course ? link.courseAction : link.item.record.displayTitle).lineLimit(2).multilineTextAlignment(.leading)
                                    Spacer(minLength: 4)
                                    if !course || !link.target.locator.isEmpty {
                                        Text(link.target.locator.nonempty ?? link.role).font(.caption).foregroundStyle(Theme.secondary)
                                    }
                                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Theme.secondary)
                                }.font(.subheadline).frame(minHeight: 44).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 18).padding(.top, 17).padding(.bottom, 11)
            .foregroundStyle(Theme.ink).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.border).allowsHitTesting(false))
        } else {
            Panel {
                SectionTitle("Choose a question to work on")
                Subtitle("A goal keeps your reading, notes and exercises together. Add a subject when you want to group goals by topic.")
                Button("Create a goal", systemImage: "scope") { create(.goal, nil) }.primaryActionStyle()
            }
        }
    }

    private func segment(_ step: Milestone, current: Milestone) -> Color {
        if step.id == current.id { return Theme.accent }
        if step.stage == .done || step.stage == .discussed { return Theme.accent.opacity(0.52) }
        return Theme.border
    }

    @ViewBuilder private func goalActions(_ item: Saved, _ goal: Goal, short: Bool = false) -> some View {
        let step = item.resumeStep(in: workspace.state)
        let target = step.map { item.reference(block: $0.id) } ?? item.ref
        if let step, goal.kind == .course {
            CourseChatLink(item: item, step: step).font(.subheadline.weight(.semibold)).buttonStyle(ActionStyle(.primary))
        } else {
            NavigationLink(value: Destination.record(item.id, target)) {
                Text(step == nil ? "Open goal" : "Resume step").font(.subheadline.weight(.semibold))
            }.buttonStyle(ActionStyle(.primary))
        }
        let ask = {
            let body = [step?.title, step?.reason.nonempty, goal.objective.nonempty].compactMap { $0 }
            path.excerpt = ReadingExcerpt(item, text: body.isEmpty ? item.title : body.joined(separator: "\n"), origin: target)
        }
        if step != nil && goal.kind == .course {
            NavigationLink(value: Destination.record(item.id, target)) {
                Label(short ? "Step" : "Step materials", systemImage: "books.vertical")
                    .font(.subheadline).frame(minHeight: 44)
            }.buttonStyle(ActionStyle())
        } else {
            Button(action: ask) {
                Label(short ? "Ask" : "Ask about this", systemImage: "bubble.left").font(.subheadline)
                    .frame(minHeight: 44).accessibilityLabel("Ask about this")
            }.buttonStyle(ActionStyle())
        }
        Menu {
            if step != nil && goal.kind == .course {
                Button("Ask about this step", systemImage: "bubble.left", action: ask)
            }
            Button("New chat for this goal", systemImage: "bubble.left") { create(.conversation, item.id) }
            Button("Sketch this step", systemImage: "pencil.tip") { workspace.drawing = workspace.newDrawing(goal: item.id, origin: target) }
            Button("Add note", systemImage: "note.text") { create(.note, item.id) }
            Button("Add exercise", systemImage: "questionmark.diamond") { create(.exercise, item.id) }
            NavigationLink(value: Destination.map(item.ref, item.id)) { Label("Roadmap", systemImage: Shelf.map.icon) }
        } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle()) }
        .tint(Theme.secondary).accessibilityLabel("Add to goal or view roadmap")
    }

    @ViewBuilder private var nextSteps: some View {
        let scoped = overview.suggestions(for: featured?.id)
        let rows = scoped.isEmpty ? overview.suggestions(for: nil) : scoped
        if !rows.isEmpty {
            SectionTitle(scoped.isEmpty || featured == nil ? "Next in this workspace" : "Next in this goal")
            Panel {
                ForEach(rows) { row in
                    NavigationLink(value: Destination.record(row.item.id, row.target.block == nil ? nil : row.target)) {
                        HStack(spacing: 12) {
                            Image(systemName: row.symbol).foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 5) {
                                Subtitle(row.action)
                                Text(mathLabel: row.title).font(.body.weight(.medium)).multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 3)
                            Image(systemName: "arrow.right").foregroundStyle(Theme.accent)
                        }.frame(minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if row.id != rows.last?.id { Divider() }
                }
            }
        }
    }

    private var subjects: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionTitle("Subjects & subfields")
                Spacer()
                Button("Add", systemImage: "plus") { create(.subject, nil) }.frame(minHeight: 44)
            }
            Panel {
                if overview.subjects.isEmpty {
                    Subtitle("Subjects are topics. Give one a parent to make it a subfield.")
                }
                ForEach(overview.subjects.prefix(showAll ? overview.subjects.count : 6)) { shelf in
                    SubjectContents(shelf: shelf)
                }
                if overview.subjects.count > 6 {
                    Button(showAll ? "Show fewer" : "All \(overview.subjects.count) topics") { showAll.toggle() }
                }
                if !overview.unfiled.isEmpty {
                    DisclosureGroup("Without a subject · \(overview.unfiled.count)") {
                        LazyVStack(spacing: 12) {
                            ForEach(overview.unfiled) { item in
                                NavigationLink(value: Destination.record(item.id)) { EntryRow(saved: item) }.buttonStyle(.plain)
                            }
                        }.padding(.top, 8)
                    }.frame(minHeight: 44)
                }
            }
        }
    }

    @ViewBuilder private var recent: some View {
        let items = overview.recent.filter { $0.id != lastOpened?.id }.prefix(3)
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle("Recently changed")
                ForEach(items) { item in
                    NavigationLink(value: Destination.record(item.id)) { EntryRow(saved: item) }.buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder private var usage: some View {
        if let report = workspace.usage, report.workspace.requests > 0 {
            MobileUsage(report: report)
        }
    }

    private var explore: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Browse")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 143), spacing: 10)], alignment: .leading, spacing: 10) {
                ForEach([Shelf.library, .subjects, .goals, .notes, .exercises, .projects, .conversations, .calculator, .results, .workspace]) { shelf in
                    NavigationLink(value: Destination.shelf(shelf)) {
                        Label(shelf.title, systemImage: shelf.icon)
                            .font(.subheadline.weight(.medium)).foregroundStyle(Theme.accent)
                            .frame(maxWidth: .infinity, minHeight: 49, alignment: .leading)
                            .padding(.horizontal, 12).background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

private struct SubjectContents: View {
    typealias Category = WorkspaceOverview.Category
    let shelf: WorkspaceOverview.Shelf
    @State private var expanded = false
    @State private var category: Category?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                NavigationLink(value: Destination.record(shelf.id)) {
                    HStack(spacing: 11) {
                        Image(systemName: shelf.depth == 0 ? "folder" : "arrow.turn.down.right")
                            .foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(mathLabel: shelf.subject.title).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                            if !shelf.items.isEmpty || shelf.subfields > 0 {
                                Text(shelf.shortSummary)
                                    .font(.footnote).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer()
                    }.multilineTextAlignment(.leading).frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if !shelf.items.isEmpty {
                    Button {
                        expanded.toggle()
                    } label: {
                        Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.subheadline)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.accessibilityLabel((expanded ? "Hide " : "Show ") + shelf.subject.title + " contents")
                }
            }
            if expanded {
                let groups = shelf.contents
                let selection = groups.first { $0.kind == category }
                let matches = selection?.rows ?? shelf.items
                Menu {
                    Button("All") { category = nil }
                    ForEach(groups, id: \.kind) { group in
                        Button(group.kind.rawValue) { category = group.kind }
                    }
                } label: {
                    Label(selection?.kind.rawValue ?? "All work", systemImage: "line.3.horizontal.decrease")
                        .font(.subheadline).frame(minHeight: 44)
                }
                LazyVStack(spacing: 14) {
                    ForEach(matches) { item in
                        NavigationLink(value: Destination.record(item.id)) { EntryRow(saved: item) }.buttonStyle(.plain)
                    }
                }
            }
        }.padding(.leading, CGFloat(min(shelf.depth, 3)) * 15)
    }
}
