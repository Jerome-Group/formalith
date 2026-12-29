import SwiftUI

struct Dashboard: View {
    @EnvironmentObject var desk: Desk
    private var recent: [Saved] {
        desk.state.active.filter { ![.goal, .subject, .proposal, .relation, .result].contains($0.kind) }
    }

    var body: some View {
        let spacious = desk.display.center >= 1030
        PaperScroll(maxWidth: spacious ? 1420 : 850) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("WORKSPACE").font(.system(size: 10, weight: .semibold)).tracking(1.4).foregroundStyle(Color.jade)
                    Text(desk.title).serif(32)
                }
                Spacer()
                if !desk.state.current.isEmpty {
                    Button { desk.visit(.map(nil)) } label: { Label("Map", systemImage: "point.3.connected.trianglepath.dotted") }
                }
                Button { desk.panel = .search } label: { Label("Search", systemImage: "magnifyingglass") }
                Button { desk.chooseImport() } label: { Label("Import", systemImage: "square.and.arrow.down") }.buttonStyle(.borderedProminent)
            }
            if desk.state.current.isEmpty {
                GettingStarted()
            } else {
                if desk.state.reviewCount > 0 {
                    HStack {
                        Image(systemName: "tray.2").foregroundStyle(Color.rust)
                        Text("Review \(desk.state.reviewCount) \(desk.state.reviewCount == 1 ? "item" : "items")")
                        Spacer()
                        Button("Open review") { desk.visit(.inbox) }
                    }.tableSurface()
                }
                if spacious && !recent.isEmpty {
                    HStack(alignment: .top, spacing: 34) {
                        VStack(alignment: .leading, spacing: 20) {
                            goals
                            QuickActions()
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .leading, spacing: 14) { history }
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    goals
                    history
                    QuickActions()
                }
            }
        }
    }

    @ViewBuilder private var goals: some View {
        let goals = desk.state.records(.goal)
        if !goals.isEmpty {
            HStack {
                SectionTitle("Work goals", goals.count)
                Spacer()
                Button("New goal…") { desk.panel = .create(.goal) }.buttonStyle(.link)
            }
            VStack(spacing: 0) {
                ForEach(goals.prefix(6)) { goal in
                    let next = goal.record.content.goal?.path.first { [.reading, .revisit, .next].contains($0.stage) }
                    EntryRow(item: goal, detail: next.map { "\($0.stage.rawValue) · \($0.title)" } ?? goal.record.text, showDate: true)
                }
            }.tableSurface(6)
        }
    }

    @ViewBuilder private var history: some View {
        if !recent.isEmpty {
            SectionTitle("Recent work")
            VStack(spacing: 0) {
                ForEach(recent.prefix(12)) { item in
                    EntryRow(item: item, detail: [item.kind.label, item.record.goals.first.map(desk.state.name)].compactMap { $0 }.joined(separator: " · "), showDate: true)
                    Divider()
                }
            }
        }
    }
}

private struct GettingStarted: View {
    @EnvironmentObject private var desk: Desk
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Start with a question").serif(23)
            Text("A work goal keeps your sources, notation, open questions and progress together. Give it a name now or start reading a paper first.")
                .foregroundStyle(.secondary).lineSpacing(4)
            HStack {
                Button("Create a goal…") { desk.panel = .create(.goal) }.buttonStyle(.borderedProminent)
                Button("Find literature") { desk.visit(.discover) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            .background(Color.chalk, in: RoundedRectangle(cornerRadius: 12))
        QuickActions()
        Divider()
        VStack(alignment: .leading, spacing: 12) {
            Text("A worked example").subhead()
            Text("When can we multiply cosets?").serif(22)
            Text("Follow a premise from a short reading into a proof, change the assumption, then test a counterexample in SageMath. Includes a Lean theorem and a LaTeX manuscript.")
                .foregroundStyle(.secondary).lineSpacing(4)
            Button("Add the example to this workspace") { desk.addExample() }
        }
    }
}

private struct QuickActions: View {
    @EnvironmentObject var desk: Desk
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Create")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 8)], spacing: 8) {
                ForEach([Kind.note, .manuscript, .notebook, .lean, .exercise, .python, .sage, .conversation], id: \.self) { kind in
                    Button { desk.panel = .create(kind) } label: {
                        Label(kind.label, systemImage: kind.symbol).frame(maxWidth: .infinity, alignment: .leading)
                    }.controlSize(.large)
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
    @State private var tag = ""
    @State private var selected: Set<UUID> = []

    private var collectionItems: [Saved] {
        desk.state.all.filter { collection.accepts($0.record) && ($0.record.belongs(to: desk.goal) || allGoals) }
    }
    private var filtered: [Saved] {
        let values = collectionItems.filter { item in
            (tag.isEmpty || item.record.tags.contains(tag)) && (query.isEmpty ||
                item.title.localizedCaseInsensitiveContains(query) || item.record.text.localizedCaseInsensitiveContains(query)
                || item.record.tags.joined(separator: " ").localizedCaseInsensitiveContains(query))
        }
        return byName ? values.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending } : values
    }

    var body: some View {
        PaperScroll {
            HStack {
                Text(collection.rawValue).serif(29)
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
                TextField("Filter \(collection.rawValue.lowercased())", text: $query).textFieldStyle(.roundedBorder)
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
                Empty("No \(collection.rawValue.lowercased()) here", query.isEmpty ? "Create or import work, or change the goal filter." : "Try a different title or tag.", symbol: collection.symbol)
            }
            LazyVStack(spacing: 0) {
                ForEach(entries) { item in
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
