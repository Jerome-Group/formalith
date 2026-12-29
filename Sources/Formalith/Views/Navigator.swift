import SwiftUI

struct Navigator: View {
    @EnvironmentObject var desk: Desk
    private var profile: NavigationSet.Profile { desk.navigation.current }
    @State private var bookmarksOpen = true
    @State private var folded: Set<UUID> = []
    @State private var goalsOpen = true
    @State private var subjectsOpen = true
    @State private var toolsOpen = true

    var body: some View {
        VStack(spacing: 0) {
            Menu {
                Button("Open workspace…") { desk.choose(create: false) }
                Button("Create workspace…") { desk.choose(create: true) }
                Button("Recent workspaces") { desk.showWelcome = true }
                if let root = desk.library?.root { Button("Show in Finder") { NSWorkspace.shared.open(root) } }
                Divider()
                Button("Customize navigator…") { desk.panel = .navigator }
            } label: {
                HStack(spacing: 9) {
                    Brand(size: 27)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Formalith").serif(17, .semibold)
                        Text(desk.title).lineLimit(1).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }.menuStyle(.borderlessButton).padding(.horizontal, 13).padding(.vertical, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    NavigatorMenu(compact: false)
                    row(.home, title: "Overview")
                    row(desk.attentionScreen)
                    row(.inbox, count: desk.state.reviewCount)
                    if !profile.shortcuts.isEmpty {
                        GroupHeader("Bookmarks", expanded: $bookmarksOpen)
                        if bookmarksOpen {
                            ForEach(profile.shortcuts, id: \.self) { ref in
                                SidebarLine(title: desk.state.shortcutName(ref),
                                            symbol: desk.state.shortcut(ref) == nil ? "clock.arrow.circlepath" : "bookmark",
                                            selected: false, emphasized: false, count: 0) { desk.visitShortcut(ref) }
                                    .contextMenu { Button("Remove bookmark") { desk.toggleShortcut(ref) } }
                            }
                        }
                    }
                    if profile.subjectsFirst { subjects; goals }
                    else { goals; subjects }
                    GroupHeader("Workspace", expanded: $toolsOpen)
                    if toolsOpen {
                        ForEach(CollectionView.allCases, id: \.self) { collection in
                            row(.collection(collection), count: desk.state.all.filter {
                                collection.accepts($0.record) && $0.record.belongs(to: desk.goal)
                            }.count)
                        }
                    }
                }.padding(.horizontal, 9).padding(.bottom, 14)
            }
            Divider()
            VStack(spacing: 2) {
                row(.discover)
                row(.calculator)
                row(.settings)
            }.padding(9)
        }.background(Color.margin)
    }

    @ViewBuilder private var subjects: some View {
        GroupHeader("Subjects", expanded: $subjectsOpen) { desk.panel = .create(.subject) }
        if subjectsOpen { hierarchy(.subject) }
    }

    @ViewBuilder private var goals: some View {
        GroupHeader("Work goals", expanded: $goalsOpen) { desk.panel = .create(.goal) }
        if goalsOpen { goalList }
    }

    @ViewBuilder private var goalList: some View {
        let entries = desk.state.records(.goal).filter(profile.includes)
        if profile.grouping == .hierarchy || entries.isEmpty { hierarchy(.goal) }
        else if profile.grouping == .recent { ForEach(entries) { item in record(item, indent: 0, children: false) } }
        else {
            let groups = Dictionary(grouping: entries) { item in
                guard let goal = item.record.content.goal else { return "Other" }
                return profile.grouping == .type ? goal.kind.rawValue : goal.grouping.nonempty ?? "Ungrouped"
            }
            ForEach(groups.keys.sorted(), id: \.self) { name in
                Text(name).font(.caption).foregroundStyle(.secondary).lineLimit(1).padding(.leading, 10).padding(.top, 7)
                ForEach(groups[name] ?? []) { item in record(item, indent: 0, children: false) }
            }
        }
    }

    private struct Branch: Identifiable {
        let item: Saved
        let depth: Int
        let children: Bool
        var id: UUID { item.id }
    }

    private func tree(_ kind: Kind) -> [Branch] {
        let records = desk.state.records(kind).filter(profile.includes).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        let ids = Set(records.map(\.id))
        let byParent = Dictionary(grouping: records) { item -> UUID? in
            let parent = item.record.content.goal?.parent ?? item.record.content.subject?.parent
            return parent.flatMap { ids.contains($0) ? $0 : nil }
        }
        var list: [Branch] = []
        var visited: Set<UUID> = []
        func append(_ item: Saved, depth: Int, visible: Bool) {
            guard visited.insert(item.id).inserted else { return }
            let children = byParent[item.id] ?? []
            if visible { list.append(Branch(item: item, depth: depth, children: !children.isEmpty)) }
            for child in children { append(child, depth: depth + 1, visible: visible && !folded.contains(item.id)) }
        }
        for root in byParent[nil] ?? [] { append(root, depth: 0, visible: true) }
        for orphan in records where !visited.contains(orphan.id) { append(orphan, depth: 0, visible: true) }
        return list
    }

    @ViewBuilder private func hierarchy(_ kind: Kind) -> some View {
        let rows = tree(kind)
        if rows.isEmpty && !desk.state.records(kind).isEmpty {
            Button("No matches · Edit filters") { desk.panel = .navigator }.buttonStyle(.link).padding(.leading, 9)
        } else if rows.isEmpty {
            Button { desk.panel = .create(kind) } label: {
                Label(kind == .goal ? "Add a goal" : "Add a subject", systemImage: "plus").foregroundStyle(.secondary)
            }.buttonStyle(.plain).padding(.horizontal, 9).padding(.vertical, 6)
        } else {
            ForEach(rows) { node in record(node.item, indent: node.depth, children: node.children) }
        }
    }

    private func record(_ item: Saved, indent: Int, children: Bool) -> some View {
        HStack(spacing: 1) {
            if children {
                Button {
                    if !folded.insert(item.id).inserted { folded.remove(item.id) }
                } label: {
                    Image(systemName: folded.contains(item.id) ? "chevron.right" : "chevron.down")
                        .font(.system(size: 9, weight: .semibold)).frame(width: 13, height: 20)
                }.buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Expand or collapse")
            }
            row(.item(item.id)).contextMenu { ItemMenu(item: item) }
        }.padding(.leading, CGFloat(min(indent, 5)) * 13)
    }

    private func row(_ screen: Screen, title: String? = nil, count: Int = 0) -> some View {
        let selected = desk.location.screen == screen
        return SidebarLine(title: title ?? screen.title(desk.state), symbol: screen.symbol(desk.state),
                           selected: selected, emphasized: screen.record != nil && desk.goal == screen.record, count: count) {
            desk.visit(screen)
        }
    }
}

private struct GroupHeader: View {
    let title: String
    @Binding var expanded: Bool
    var add: (() -> Void)?
    init(_ title: String, expanded: Binding<Bool>, add: (() -> Void)? = nil) {
        self.title = title
        self._expanded = expanded
        self.add = add
    }
    var body: some View {
        HStack {
            Button { expanded.toggle() } label: {
                HStack {
                    Text(title).subhead()
                    Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.system(size: 8, weight: .medium)).foregroundStyle(.tertiary)
                    Spacer()
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if let add { Glyph("Add to " + title, "plus", action: add) }
        }.padding(.leading, 9).frame(height: 26).padding(.top, 12)
    }
}

private struct SidebarLine: View {
    var title: String
    var symbol: String
    var selected: Bool
    var emphasized: Bool
    var count: Int
    var action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).frame(width: 17).foregroundStyle(selected || emphasized ? Color.jade : .secondary)
                Text(title).lineLimit(1).fontWeight(selected || emphasized ? .medium : .regular)
                Spacer(minLength: 0)
                if count > 0 { Text("\(count)").monospacedDigit().font(.caption).foregroundStyle(.secondary) }
            }.padding(.horizontal, 8).frame(height: 29)
                .foregroundStyle(selected ? Color.jade : Color.primary)
                .background(selected ? Color.jade.opacity(0.115) : hover ? Color.secondary.opacity(0.085) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover = $0 }.help(title)
    }
}
