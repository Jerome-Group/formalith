import SwiftUI

struct InspectorPane: View {
    @EnvironmentObject var desk: Desk
    var body: some View {
        VStack(spacing: 0) {
            Picker("Inspector", selection: $desk.inspector) {
                ForEach(Inspector.allCases, id: \.self) { Text($0.rawValue) }
            }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 10).padding(.vertical, 8)
            Divider()
            switch desk.inspector {
            case .chat: AgentPane()
            case .marks: RelatedNotes()
            case .details:
                if let selected = desk.selected { Details(item: selected).id(selected.id) }
                else { WorkspaceDetails() }
            case .history:
                if let selected = desk.selected { RevisionList(item: selected).id(selected.id) }
                else { Empty("Open a document", "Its earlier versions will appear here.", symbol: "clock.arrow.circlepath") }
            }
            Spacer(minLength: 0)
        }.background(Color.margin.opacity(0.55))
    }
}

struct MembershipPicker: View {
    @EnvironmentObject var desk: Desk
    let item: Saved
    let type: Kind
    private var values: [UUID] { type == .goal ? item.record.goals : item.record.subjects }
    private var options: [Saved] { desk.state.records(type).filter { $0.id != item.id } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionTitle(type == .goal ? "Work goals" : "Subjects")
                Spacer()
                Menu {
                    ForEach(options) { other in
                        Toggle(other.title, isOn: Binding(get: { values.contains(other.id) }, set: { toggle(other.id, on: $0) }))
                    }
                    if options.isEmpty { Text("Create a " + type.label.lowercased() + " first") }
                } label: { MenuGlyph("Change filing", "plus") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Change filing").accessibilityLabel("Change filing")
            }
            ForEach(values, id: \.self) { id in
                HStack {
                    Button(MathLabel.plain(desk.state.name(id))) { desk.visit(.item(id)) }.buttonStyle(.link).lineLimit(2)
                    Spacer()
                    Glyph("Unfile", "minus.circle") { toggle(id, on: false) }
                }
                if type == .goal { Importance(item: item, goal: id) }
            }
        }
    }

    private func toggle(_ id: UUID, on: Bool) {
        desk.mutate(item.id) { record in
            var list = type == .goal ? record.goals : record.subjects
            list.removeAll { $0 == id }
            if on { list.append(id) }
            if type == .goal { record.goals = list } else { record.subjects = list }
        }
    }
}

struct Importance: View {
    @EnvironmentObject var desk: Desk
    var item: Saved
    var goal: UUID
    var body: some View {
        HStack(spacing: 4) {
            Text("Attention").font(.caption).foregroundStyle(.secondary)
            ForEach(1...5, id: \.self) { rating in
                Button { desk.mutate(item.id) { $0.importance[goal.uuidString] = rating } } label: {
                    Image(systemName: rating > item.record.priority(in: goal) ? "circle" : "circle.fill")
                        .font(.system(size: 10)).foregroundStyle(Color.jade)
                }.buttonStyle(.plain).accessibilityLabel("Attention \(rating) of 5")
            }
            if item.record.importance[goal.uuidString] != nil {
                Button("Reset") { desk.mutate(item.id) { $0.importance.removeValue(forKey: goal.uuidString) } }.buttonStyle(.link).font(.caption)
            }
        }.help("Controls emphasis on the map and in agent context. Credibility is assessed separately.")
    }
}

private struct Details: View {
    @EnvironmentObject var desk: Desk
    var item: Saved
    @State private var tags = ""
    @State private var suggestions: [MSCEntry] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Badge(item.kind.label)
                    Spacer()
                    Menu("Actions") { ItemMenu(item: item) }.fixedSize()
                }
                LabeledText("Title", desk.binding(item, \.title))
                if let source = item.record.content.source { SourceDetails(item: item, source: desk.fields(item, \.source, source)) }
                if let goal = item.record.content.goal {
                    LabeledText("Open questions", desk.fields(item, \.goal, goal).questions, lines: 2)
                    Button("Inspect agent context…") { desk.panel = .context }
                }
                if item.kind != .goal && item.kind != .subject { Divider(); MembershipPicker(item: item, type: .goal) }
                if item.kind != .subject { Divider(); MembershipPicker(item: item, type: .subject) }
                if item.kind == .source || item.kind == .note || item.kind == .goal {
                    Button("Suggest MSC2020 subjects") {
                        desk.perform("Suggest subjects") { _ in
                            suggestions = try await MSCCatalog.load().suggest(for: item.record)
                        }
                    }.buttonStyle(.link)
                    ForEach(suggestions) { entry in
                        Button("\(entry.code) · \(entry.title)") { file(entry) }.buttonStyle(.plain)
                            .multilineTextAlignment(.leading).font(.caption).help("File under this suggested subject")
                    }
                    if !suggestions.isEmpty { Text(MSCCatalog.attribution).font(.caption2).foregroundStyle(.secondary) }
                }
                Divider()
                Text("Tags").subhead()
                HStack {
                    TextField("Add tags separated by commas", text: $tags).field().onSubmit { addTags() }
                    Glyph("Add tags", "plus.circle") { addTags() }
                }
                ForEach(item.record.tags, id: \.self) { tag in
                    HStack {
                        Text("# " + tag)
                        Spacer()
                        Glyph("Remove tag", "xmark") { desk.mutate(item.id) { $0.tags.removeAll { $0 == tag } } }
                            .accessibilityValue(tag)
                    }
                }
                Divider()
                HStack {
                    SectionTitle("Connected")
                    Spacer()
                    Glyph("Create link", "link.badge.plus") { desk.panel = .connect(item.ref) }
                }
                ForEach(desk.state.links(for: item.id)) { link in
                    if let relation = link.record.content.relation {
                        let other = relation.from.record == item.id ? relation.to : relation.from
                        ReferenceButton(ref: other)
                        if relation.tentative { Badge("Tentative", .rust) }
                        Text(relation.reason).font(.callout).foregroundStyle(.secondary)
                        Button("Inspect link") { desk.visit(.item(link.id)) }.buttonStyle(.link)
                    }
                }
                Divider()
                DisclosureGroup("Technical details") {
                    VStack(alignment: .leading, spacing: 8) {
                        Button("Copy record ID") { copyString(item.id.uuidString) }
                        Button("Copy revision ID") { copyString(item.revision) }
                        Button("Inspect structured record") {
                            desk.attempt { desk.panel = .inspect(item.title, String(decoding: try Codec.encode(item.record, pretty: true), as: UTF8.self)) }
                        }
                    }.buttonStyle(.link).frame(maxWidth: .infinity, alignment: .leading)
                }
            }.padding(15).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func file(_ entry: MSCEntry) {
        desk.attempt {
            let existing = desk.state.records(.subject).first { $0.record.content.subject?.code == entry.code }
            let subject = try existing ?? desk.add(Record(title: entry.title, content: .subject(Subject(code: entry.code, overview: entry.description))), navigate: false)
            desk.mutate(item.id) { if !$0.subjects.contains(subject.id) { $0.subjects.append(subject.id) } }
        }
    }

    private func addTags() {
        let list = tags.split(separator: ",").compactMap { String($0).nonempty }
        desk.mutate(item.id) { record in
            for tag in list where !record.tags.contains(tag) { record.tags.append(tag) }
        }
        tags = ""
    }
}

struct WorkspaceDetails: View {
    @EnvironmentObject var desk: Desk
    var embedded = false

    var body: some View {
        if embedded { details } else { ScrollView { details.padding(16) } }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(mathLabel: desk.title).serif(21)
            if let library = desk.library {
                Text(library.root.path).textSelection(.enabled).font(.callout)
                Button("Show in Finder") { NSWorkspace.shared.open(library.root) }
                Divider()
                DisclosureGroup("Storage and backups") {
                    WorkspaceStorageView(library: library).id(library.root)
                }
                DisclosureGroup("Technical details") {
                    Button("Copy workspace ID") { copyString(library.id.uuidString) }.buttonStyle(.link)
                    if let id = desk.writer?.instance {
                        Button("Copy writer ID") { copyString(id.uuidString) }.buttonStyle(.link)
                    }
                }
                Button("Merge another copy…") {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = false
                    panel.canChooseDirectories = true
                    panel.prompt = "Merge"
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    desk.perform("Merge workspace") { lib in
                        let snapshot = try await Task.detached { try lib.merge(url) }.value
                        desk.adopt(snapshot)
                        desk.visit(.inbox)
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct RelatedNotes: View {
    @EnvironmentObject var desk: Desk
    @State private var all = false
    @State private var query = ""
    @State private var filter = MarginFilter.active
    private var marks: [LibraryState.Margin] {
        let source = desk.selected?.record.content.annotation?.passage.record ?? desk.selected?.id
        return desk.state.margins(for: all ? nil : source, filter: filter, query: query)
    }
    private var notes: [Saved] {
        desk.state.records(.note, goal: all ? nil : desk.goal)
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionTitle("In the margin")
                    Spacer()
                    Toggle("All", isOn: $all)
                }
                if let ref = desk.clip { Button("Annotate last selection…") { desk.panel = .annotation(ref) }.buttonStyle(.link) }
                HStack {
                    TextField("Search margin", text: $query).textFieldStyle(.roundedBorder)
                    Picker("Filter", selection: $filter) {
                        ForEach(MarginFilter.allCases, id: \.self) { mode in
                            Text(mode == .earlier ? "Earlier versions" : mode.rawValue.capitalized)
                        }
                    }.labelsHidden().fixedSize()
                }
                ForEach(marks) { row in
                    if let entry = desk.state.current[row.id], let mark = entry.record.content.annotation {
                        VStack(alignment: .leading, spacing: 6) {
                            ReferenceButton(ref: mark.passage)
                            HStack {
                                if row.historical { Badge("Earlier version", .rust) }
                                if row.copies > 1 { Badge("\(row.copies) alike", .rust) }
                                if mark.settled == true { Badge("Settled") }
                            }
                            MathPaper(mark.displayed.clipped(480), size: 13)
                            HStack {
                                Button("Open") { desk.visit(.item(entry.id)) }
                                Button("Discuss") { desk.discussAnnotation(entry) }
                                Button(mark.settled == true ? "Reopen" : "Settle") {
                                    desk.mutate(entry.id) { $0.content.annotation?.settled = mark.settled != true }
                                }
                            }.buttonStyle(.link)
                        }.frame(maxWidth: .infinity, alignment: .leading).tableSurface()
                    }
                }
                Divider()
                HStack {
                    SectionTitle("Notes")
                    Spacer()
                    Glyph("New note", "plus") { desk.panel = .create(.note) }
                }
                ForEach(notes) { item in EntryRow(item: item, detail: item.record.text.clipped(80)) }
            }.padding(13)
        }
    }
}

private struct RevisionList: View {
    @EnvironmentObject var desk: Desk
    let item: Saved
    @State private var history: [Saved] = []
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 15) {
                SectionTitle("Versions")
                Text("Restoring saves a new version. Earlier edits stay in the history.").font(.callout).foregroundStyle(.secondary)
                ForEach(history, id: \.revision) { version in
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text(version.author).fontWeight(.medium)
                            if version.revision == item.revision { Badge("Current") }
                            Spacer()
                            Glyph("Copy revision", "doc.on.doc") { copyString(version.revision) }
                        }
                        Text(version.date.formatted(date: .abbreviated, time: .standard)).font(.caption).foregroundStyle(.secondary)
                        Text(verbatim: version.record.text.clipped(120)).lineLimit(3)
                        HStack {
                            Button("View version") { desk.panel = .previous(version, version.ref) }
                            ForEach(version.parents, id: \.self) { parent in
                                if let prior = history.first(where: { $0.revision == parent }) {
                                    Button(version.parents.count > 1 ? "From " + prior.author + " · " + prior.date.formatted(date: .omitted, time: .standard) : "Changes") {
                                        desk.panel = .change(prior, version, prior.ref)
                                    }
                                }
                            }
                        }.buttonStyle(.link)
                    }.tableSurface()
                }
            }.padding(14)
        }.task(id: item.revision) {
            guard let lib = desk.library else { return }
            do { history = try await Task.detached { try lib.history(item.id) }.value }
            catch { desk.report(error) }
        }
    }
}

private struct WorkspaceStorageView: View {
    @EnvironmentObject var desk: Desk
    let library: Library
    @State private var usage: StorageReport?
    @State private var message = ""
    @State private var compact = false
    @State private var activeOnly = false
    @State private var selectedGoal: UUID?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Local storage").subhead()
            if let usage {
                Text("\(usage.saved.revisions) revisions · \(size(usage.saved.objectBytes + usage.saved.revisionBytes))")
                Text("\(size(usage.searchCacheBytes)) of local search data").foregroundStyle(.secondary)
                HStack {
                    Button("Refresh") { Task { await refresh() } }
                    Button("Clear cache") {
                        desk.attempt { try SearchCache(library).trim(all: true); Task { await refresh() } }
                    }.disabled(usage.searchCacheBytes == 0)
                }
                RecordPicker(label: "Copy", entries: desk.state.records(.goal), selection: $selectedGoal, none: "Whole workspace")
                Toggle("Start with active records only", isOn: $activeOnly)
                if usage.saved.unreferenced > 0 && selectedGoal == nil && !activeOnly {
                    Toggle("Leave unattached files out of the copy (\(size(usage.saved.unreferenced)))", isOn: $compact)
                }
                Text("For private use. Copies keep all versions and linked material, even from archived records or other goals. Merge with the original to restore omitted work.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Save verified copy…") { backup() }.disabled(!usage.saved.pending.isEmpty)
                if !usage.saved.pending.isEmpty { Text("Waiting for complete files.").foregroundStyle(Color.rust) }
            }
            if !message.isEmpty { Text(message).font(.callout).textSelection(.enabled) }
            if busy { ProgressView().controlSize(.small) }
        }.disabled(busy).task { await refresh() }
    }

    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    private func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let lib = library
            usage = try await Task.detached(priority: .utility) { try StorageReport(lib) }.value
        } catch { message = error.localizedDescription }
    }

    private func backup() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = desk.title + " copy"
        panel.canCreateDirectories = true
        panel.prompt = "Save copy"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        busy = true
        let referencedOnly = compact
        let active = activeOnly
        let target = selectedGoal
        desk.perform("Save workspace copy", finish: { busy = false }) { source in
            let task = Task.detached(priority: .utility) {
                try source.backup(to: url, referencedOnly: referencedOnly, activeOnly: active, goal: target)
            }
            let report = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            message = "Verified \(report.revisions) revisions and \(report.objects) attached files at \(url.path)"
            desk.tell("Saved a verified workspace copy")
        }
    }
}
