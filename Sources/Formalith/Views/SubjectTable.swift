import SwiftUI

struct SubjectTable: View {
    @EnvironmentObject private var desk: Desk
    @Environment(\.documentSize) private var space
    let overview: WorkspaceOverview
    @State private var open: UUID?
    @State private var showingUnfiled = false

    private var columns: Bool { space.width >= 1180 || (800..<1030).contains(space.width) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionTitle("Subjects & subfields", overview.subjects.count)
                Spacer()
                Button { desk.begin(.subject) } label: {
                    Label("New subject", systemImage: "plus")
                }.buttonStyle(ActionStyle(.plain))
            }
            if overview.subjects.isEmpty {
                Text("Organize work by topic. Create Algebra, add a subfield like Groups, then file a goal or note under it.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !overview.subjects.isEmpty || !overview.unfiled.isEmpty {
                VStack(spacing: 0) {
                    if columns {
                        HStack(spacing: 0) {
                            Text("Topic").frame(maxWidth: .infinity, alignment: .leading)
                            ForEach(WorkspaceOverview.Category.allCases, id: \.self) { category in
                                Text(category.rawValue).frame(width: 64)
                            }
                            Color.clear.frame(width: 70, height: 1)
                        }.font(.callout.weight(.medium)).foregroundStyle(Theme.secondary)
                            .padding(.horizontal, 7).padding(.vertical, 8)
                    }
                    ForEach(overview.subjects) { shelf in
                        if columns || shelf.id != overview.subjects.first?.id { Divider() }
                        ShelfRow(subject: shelf.subject, depth: shelf.depth, items: shelf.items, columns: columns,
                                 expanded: Binding(get: { open == shelf.id }, set: { open = $0 ? shelf.id : nil }))
                    }
                    if !overview.unfiled.isEmpty {
                        if columns || !overview.subjects.isEmpty { Divider() }
                        ShelfRow(subject: nil, depth: 0, items: overview.unfiled, columns: columns, expanded: $showingUnfiled)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).tableSurface(10)
                if overview.subjects.contains(where: { $0.depth > 0 }) {
                    Text("Parent totals include work in their subfields.").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct ShelfRow: View {
    typealias Category = WorkspaceOverview.Category
    @EnvironmentObject private var desk: Desk
    let subject: Saved?
    let depth: Int
    let items: [Saved]
    let columns: Bool
    @Binding var expanded: Bool
    @State private var filter: Category?
    @State private var count = 8

    private var title: String { subject?.title ?? "No subject" }

    var body: some View {
        let groups = Dictionary(grouping: items) { Category($0.kind) }
        let categories = Category.allCases.filter { groups[$0] != nil }
        let visible = filter.map { groups[$0] ?? [] } ?? items
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 0) {
                Button { expanded.toggle() } label: {
                    HStack(spacing: 9) {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .medium)).foregroundStyle(Theme.secondary).frame(width: 11)
                        Image(systemName: subject == nil ? "tray" : depth > 0 ? "arrow.turn.down.right" : "folder")
                            .foregroundStyle(depth == 0 ? Theme.accent : Theme.secondary)
                        Text(mathLabel: title).fontWeight(depth == 0 ? .semibold : .medium).lineLimit(2).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }.padding(.leading, CGFloat(min(4, depth)) * 15).frame(minHeight: 29).contentShape(Rectangle())
                }.buttonStyle(.plain).help(title).accessibilityValue(expanded ? "Expanded" : "Collapsed")
                if columns {
                    ForEach(Category.allCases, id: \.self) { category in
                        categoryButton(category, groups[category]?.count ?? 0)
                    }
                }
                HStack(spacing: 4) {
                    if let subject {
                        Menu {
                            Button("New subfield") { desk.panel = .create(.subject, subject: subject.id) }
                            Button("New goal") { desk.panel = .create(.goal, subject: subject.id) }
                            Button("New note") { desk.panel = .create(.note, subject: subject.id) }
                        } label: {
                            Image(systemName: "plus").frame(width: 22, height: 22)
                        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().tint(Theme.secondary)
                            .help("Add to " + title).accessibilityLabel("Add to " + title)
                        Glyph("Open " + title, "arrow.up.right") { desk.visit(.item(subject.id)) }
                    } else {
                        Button("Organize") {
                            desk.workspaceChat(draft: "Suggest how to file work with no subject under existing goals and topics. Wait for me to confirm before making changes.")
                        }.buttonStyle(.plain).foregroundStyle(Theme.accent).help("Plan with workspace chat")
                    }
                }.frame(width: 70, alignment: .trailing)
            }
            if !columns && !items.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 6, alignment: .leading)], spacing: 5) {
                    ForEach(categories, id: \.self) { category in
                        categoryButton(category, groups[category]?.count ?? 0)
                    }
                }.padding(.leading, 20 + CGFloat(min(depth, 4)) * 15)
            }
            if expanded {
                if items.isEmpty {
                    Text("Use + to add a goal, note or subfield.").foregroundStyle(.secondary)
                } else {
                    Picker("Show", selection: $filter) {
                        Text("All work").tag(nil as Category?)
                        ForEach(categories, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                    }.fixedSize()
                    ForEach(visible.prefix(count)) { entry in
                        EntryRow(item: entry, detail: entry.kind.label, showDate: true)
                    }
                    if visible.count > count { Button("Show more") { count += 16 }.buttonStyle(.link) }
                }
            }
        }
        .padding(.horizontal, 7).padding(.vertical, 8)
        .onChange(of: filter) { _, _ in count = 8 }
        .onChange(of: expanded) { _, open in if !open { filter = nil; count = 8 } }
        .onChange(of: categories) { _, updated in if let filter, !updated.contains(filter) { self.filter = nil } }
    }

    private func categoryButton(_ category: Category, _ number: Int) -> some View {
        let label = category.summary(number)
        let selected = expanded && filter == category
        return Button {
            filter = selected ? nil : category
            expanded = true
        } label: {
            Text(columns ? (number == 0 ? "–" : number.formatted()) : label)
                .monospacedDigit().foregroundStyle(selected ? Theme.accent : number > 0 ? Theme.secondary : Theme.secondary.opacity(0.5))
                .frame(width: columns ? 64 : nil).frame(minHeight: columns ? 29 : 21)
                .background(selected ? Theme.mist : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(number == 0).help(label).accessibilityLabel(title + ", " + label)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct GoalRoadmap: View {
    @EnvironmentObject private var desk: Desk
    let item: Saved
    let goal: Goal
    var full = false
    private var steps: ArraySlice<Milestone> {
        guard !full else { return goal.path[...] }
        let index = item.resumeStep(in: desk.state).flatMap { step in goal.path.firstIndex { $0.id == step.id } } ?? goal.path.count
        let first = max(0, min(index - 1, goal.path.count - 4))
        return goal.path.dropFirst(first).prefix(4)
    }

    var body: some View {
        let resume = item.resumeStep(in: desk.state)
        let guide = desk.overview.courses[item.id]
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: full) {
                HStack(alignment: .top, spacing: 0) {
                    ForEach(steps) { step in
                        let current = step.id == resume?.id
                        let status = guide?.row(for: step)?.label ?? step.stage.rawValue
                        let color = step.stage == .revisit ? Color.rust : current || step.stage == .done ? Color.jade : .secondary
                        Button {
                            desk.visit(.item(item.id), anchor: item.reference(block: step.id))
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 4) {
                                    Image(systemName: icon(step.stage)).foregroundStyle(color)
                                    Text(status).font(.caption).foregroundStyle(color)
                                    if step.id != steps.last?.id {
                                        Rectangle().frame(height: 1).foregroundStyle(Color.secondary.opacity(0.3))
                                        Image(systemName: "chevron.right").font(.system(size: 8)).foregroundStyle(.secondary)
                                    }
                                }
                                Text(mathLabel: step.displayTitle).font(.callout.weight(current ? .semibold : .regular))
                                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            }.frame(width: 144, alignment: .leading).padding(.trailing, 10).contentShape(Rectangle())
                        }.buttonStyle(.plain).help(step.title).id(step.id).accessibilityLabel(status + " · " + step.title)
                    }
                }.padding(.vertical, 6)
            }.onAppear { if let next = resume { proxy.scrollTo(next.id, anchor: .center) } }
        }
    }

    private func icon(_ stage: Milestone.Stage) -> String {
        switch stage {
        case .done: "checkmark.circle.fill"
        case .reading: "record.circle"
        case .revisit: "questionmark.circle"
        case .discussed: "bubble.left"
        case .next: "circle"
        }
    }
}
