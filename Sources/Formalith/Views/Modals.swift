import SwiftUI

struct Modal: View {
    @EnvironmentObject private var desk: Desk
    var panel: Panel
    var body: some View {
        switch panel {
        case .exchange(let item): CollaborationPanel(item: item)
        case .create(let kind): CreatePanel(kind: kind)
        case .search: SearchPanel()
        case .jobs: JobsPanel()
        case .importFiles(let urls): IntakePanel(urls: urls)
        case .export(let item): ExportPanel(item: item)
        case .inspect(let title, let text): InspectPanel(title: title, text: text)
        case .connect(let ref): LinkPanel(from: ref)
        case .context: ContextPanel()
        case .previous(let item, let ref): EarlierPanel(item: item, ref: ref)
        case .annotation(let ref): MarginPanel(ref: ref)
        case .merge(let id): MergePanel(id: id)
        case .premises(let id, let block): PremisePanel(note: id, block: block)
        }
    }
}

struct SheetTop: View {
    @Environment(\.dismiss) var dismiss
    var title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        HStack {
            Text(title).serif(21).lineLimit(2)
            Spacer()
            Glyph("Close", "xmark.circle.fill") { dismiss() }.keyboardShortcut(.cancelAction)
        }
    }
}

struct CreatePanel: View {
    @EnvironmentObject private var desk: Desk
    var kind: Kind
    @State private var title = ""
    @State private var goal: UUID?
    @State private var subject: UUID?
    @State private var type = Goal.Kind.study
    @State private var noteType = Note.Kind.study
    @State private var objective = ""
    @State private var code = ""
    @FocusState private var focus: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetTop("New " + kind.label.lowercased())
            TextField(kind == .goal ? "What do you want to understand or establish?" : "Title", text: $title)
                .font(.title3).field().focused($focus).onSubmit { create() }
            if kind == .goal {
                Picker("Purpose", selection: $type) { ForEach(Goal.Kind.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
                LabeledText("Objective", $objective, "What would a satisfying answer look like?", lines: 3)
            }
            if kind == .note {
                Picker("Note", selection: $noteType) { ForEach(Note.Kind.allCases, id: \.self) { Text($0.rawValue) } }
            }
            if kind == .subject { LabeledText("Optional MSC2020 code", $code, "e.g. 20-XX") }
            if kind != .subject {
                RecordPicker(label: kind == .goal ? "Part of" : "Work goal", entries: desk.state.records(.goal), selection: $goal)
            }
            if !desk.state.records(.subject).isEmpty {
                RecordPicker(label: kind == .subject ? "Parent subject" : "File under", entries: desk.state.records(.subject), selection: $subject)
            }
            HStack {
                if kind == .source {
                    Button("Import an existing source…") { desk.panel = nil; DispatchQueue.main.async { desk.chooseImport() } }
                }
                Spacer()
                Button("Create") { create() }.keyboardShortcut(.defaultAction).disabled(title.trimmed.isEmpty)
            }
        }.sheetSurface().onAppear {
            focus = true
            if kind != .goal { goal = desk.goal }
            subject = desk.selected?.kind == .subject ? desk.selected?.id : desk.selected?.record.subjects.first
        }
    }

    private func create() {
        guard let text = title.nonempty else { return }
        desk.attempt {
            var record = try Record.make(kind: kind, title: text, goal: goal)
            if kind == .goal { record.content = .goal(Goal(kind: type, parent: goal, objective: objective)) }
            if kind == .note { record.content = .note(Note(type: noteType, originGoal: goal)) }
            if kind == .subject { record.content = .subject(Subject(code: code.trimmed, parent: subject)) }
            else if let subject { record.subjects = [subject] }
            let item = try desk.add(record)
            if item.kind == .conversation { desk.switchChat(item.id, in: desk.goal) }
        }
    }
}

struct RecordPicker: View {
    var label: String
    var entries: [Saved]
    @Binding var selection: UUID?
    var none = "None"
    var body: some View {
        Picker(label, selection: $selection) {
            Text(none).tag(UUID?.none)
            ForEach(entries) { item in Text(item.title).tag(Optional(item.id)) }
            if let selection, !entries.contains(where: { $0.id == selection }) {
                Text("Unavailable").tag(Optional(selection))
            }
        }
    }
}

struct JobsPanel: View {
    @EnvironmentObject private var desk: Desk
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetTop("Running tasks")
            if desk.jobs.isEmpty { Empty("No running tasks", "Saved outputs are in Results.", symbol: "checkmark.circle") }
            ForEach(desk.jobs) { job in
                HStack {
                    ProgressView().controlSize(.small)
                    VStack(alignment: .leading) {
                        Text(job.label)
                        Text(job.id.uuidString).font(.caption.monospaced()).textSelection(.enabled).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(job.started, style: .timer)
                    Button("Stop") { job.cancel() }
                }
            }
        }.sheetSurface(575)
    }
}

struct InspectPanel: View {
    var title: String
    var text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            SheetTop(title)
            ScrollView {
                Text(verbatim: text).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 430).tableSurface()
            Button("Copy") { copyString(text) }
        }.sheetSurface(740)
    }
}

struct SearchPanel: View {
    @EnvironmentObject var desk: Desk
    @State private var query = ""
    @State private var results: SearchResults?
    @State private var status = ""
    @State private var literal = false
    @State private var scoped = false
    @FocusState private var focus: Bool

    private var entries: [Saved] { desk.state.active.filter { !scoped || $0.record.belongs(to: desk.goal) } }
    private var matches: [Saved] {
        Array(entries.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) ||
            $0.record.tags.contains(where: { $0.localizedCaseInsensitiveContains(query) }) }.prefix(10))
    }
    private var key: String { "\(query)|\(literal)|\(scoped)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "magnifyingglass").font(.title3).foregroundStyle(.secondary)
                TextField("Search titles, text, symbols and passages", text: $query).textFieldStyle(.plain).font(.title3)
                    .focused($focus).onSubmit {
                        if let match = matches.first { open(match) }
                        else if let first = results?.passages.first { open(first) }
                    }
                Glyph("Close", "xmark.circle.fill") { desk.panel = nil }.keyboardShortcut(.cancelAction)
            }
            HStack {
                Toggle("Exact symbols", isOn: $literal)
                if desk.goal != nil { Toggle("Current goal", isOn: $scoped) }
                Spacer()
                Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if !matches.isEmpty {
                        Text(query.isEmpty ? "Recent" : "Titles and tags").subhead()
                        ForEach(matches) { item in EntryRow(item: item, detail: item.kind.label, action: { open(item) }) }
                    }
                    if let results {
                        SectionTitle(results.engine, results.passages.count).padding(.top, 8)
                        ForEach(Array(results.passages.enumerated()), id: \.offset) { _, row in
                            Button { open(row) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(desk.state.caption(row.reference)).fontWeight(.medium).foregroundStyle(Color.jade)
                                    Text(verbatim: row.text).foregroundStyle(.secondary).lineLimit(3)
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(6).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Divider()
                        }
                        if !results.unavailable.isEmpty {
                            DisclosureGroup("Unindexed material · \(results.unavailable.count)") {
                                Text(results.unavailable.joined(separator: "\n")).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }.frame(height: 414)
        }.sheetSurface(665).onAppear { focus = true }
            .task(id: key) {
                results = nil
                status = ""
                guard let library = desk.library, let text = query.nonempty else { return }
                let snapshot = entries
                let exact = literal
                do {
                    try await Task.sleep(for: .milliseconds(230))
                    status = "Looking through passages…"
                    let task = Task.detached(priority: .userInitiated) {
                        try PassageSearch.run(text, library: library, entries: snapshot, literal: exact)
                    }
                    let response = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
                    try Task.checkCancellation()
                    results = response
                    status = "\(response.count) passages checked"
                } catch { if !Task.isCancelled { status = error.localizedDescription } }
            }
    }

    func open(_ item: Saved) { desk.panel = nil; desk.visit(.item(item.id)) }
    func open(_ hit: Passage) { desk.follow(hit.reference) }
}
