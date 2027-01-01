import SwiftUI

struct Modal: View {
    @EnvironmentObject private var desk: Desk
    var panel: Panel
    var body: some View {
        switch panel {
        case .workspaces: WorkspacePicker(list: desk.workspaces).sheetSurface(580)
        case .drawing(let draft): NoteDrawing(draft: draft)
        case .citation(let link):
            VStack(alignment: .leading, spacing: 12) {
                SheetTop(link.status(in: desk.state).rawValue)
                Text(link.label).font(.headline)
                if link.status(in: desk.state) == .ambiguous {
                    ScrollView {
                        ForEach(link.targets, id: \.self) { ref in
                            if let item = try? desk.library?.dereference(ref), item.contains(ref) {
                                Button { desk.openReference(ref) } label: {
                                    VStack(alignment: .leading) {
                                        Text(item.caption(for: ref))
                                        Text([item.record.content.source?.filename, item.date.formatted(), item.author]
                                            .compactMap { $0 }.joined(separator: " · ")).font(.caption)
                                    }.frame(maxWidth: .infinity, alignment: .leading).tableSurface()
                                }.buttonStyle(.plain)
                            } else { Text("Missing version").foregroundStyle(.secondary) }
                        }
                    }.frame(maxHeight: 320)
                } else {
                    Text("The cited version or location could not be found. Check the original link or refresh the workspace.")
                    if let ref = link.resolved, ref.sourceDigest != nil, !desk.state.available(ref) { ReferenceButton(ref: ref) }
                }
            }.padding().frame(width: 460)
        case .usage(let scope, let request): UsagePanel(scope: scope, request: request)
        case .nearby: NearbyPanel()
        case .joinMac: NearbyPanel(opensDirectory: true)
        case .navigator: NavigatorSettings()
        case .switcher(let scope): Switcher(scope: scope)
        case .edition(let item, let link): EditionPanel(item: item, link: link)
        case .readingPath(let item): ReadingPathBuilder(item: item)
        case .readingHistory(let ref): ReadingHistory(passage: ref)
        case .gather(let initial): GatherPanel(initial: initial)
        case .exchange(let item): CollaborationPanel(item: item)
        case .create(let kind, let id): CreatePanel(kind: kind, initialSubject: id)
        case .search(let initial): SearchPanel(initial)
        case .jobs: JobsPanel()
        case .importFiles(let urls): IntakePanel(urls: urls)
        case .export(let item): ExportPanel(item: item)
        case .inspect(let title, let text): InspectPanel(title: title, text: text)
        case .connect(let ref): LinkPanel(from: ref)
        case .request(let turn, let trace): RequestPanel(turn: turn, trace: trace)
        case .context: ContextPanel()
        case .change(let earlier, let later, let ref): EarlierPanel(item: earlier, ref: ref, compared: later)
        case .previous(let item, let ref): EarlierPanel(item: item, ref: ref)
        case .annotation(let ref): MarginPanel(ref: ref)
        case .merge(let id): MergePanel(id: id)
        case .premises(let id, let block): PremisePanel(note: id, block: block)
        }
    }
}

struct SheetTop: View {
    @Environment(\.confirmDiscard) private var confirmDiscard
    @Environment(\.dismiss) var dismiss
    var title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        HStack {
            Text(title).serif(21).lineLimit(2)
            Spacer()
            Glyph("Close", "xmark.circle.fill") {
                if let confirmDiscard { confirmDiscard.wrappedValue = true } else { dismiss() }
            }.keyboardShortcut(.cancelAction)
        }
    }
}

struct CreatePanel: View {
    @EnvironmentObject private var desk: Desk
    var kind: Kind
    var initialSubject: UUID?
    @State private var title = ""
    @State private var goal: UUID?
    @State private var subject: UUID?
    @State private var type = Goal.Kind.study
    @State private var noteType = Note.Kind.study
    @State private var outline = NoteOutline.blank
    @State private var model: UUID?
    @State private var objective = ""
    @State private var abstract = ""
    @State private var author = ""
    @State private var template: ProjectTemplate?
    @State private var code = ""
    @FocusState private var focus: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetTop("New " + kind.label.lowercased())
            if kind == .subject {
                Text("Subjects group related work. Choose a parent to make this a subfield.").foregroundStyle(.secondary)
            } else if kind == .goal {
                Text("A goal keeps a reading path, chats and material together. You can file it under a subject or leave it independent.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            TextField(kind == .goal ? "What do you want to understand or establish?" : "Title", text: $title)
                .font(.title3).field().focused($focus).onSubmit { create() }
            if kind == .goal {
                Picker("Purpose", selection: $type) { ForEach(Goal.Kind.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
                if type == .course { Text("Give each lecture, tutorial or past paper one step. Its questions and follow-ups stay in one chat.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                LabeledText("Objective", $objective, "What would a satisfying answer look like?", lines: 3)
            }
            if kind == .note {
                Picker("Start from", selection: $outline) {
                    ForEach(NoteOutline.allCases, id: \.self) { option in Text(mathLabel: option.title) }
                }.onChange(of: outline) { _, updated in noteType = updated.kind }
                if outline == .reuse {
                    RecordPicker(label: "Outline", entries: desk.state.records(.note), selection: $model)
                        .onChange(of: model) { _, id in
                            if let id, let note = desk.state.current[id]?.record.content.note { noteType = note.type }
                        }
                    Text("Copies headings and empty sections. Citations, arguments and assessments stay in the original note.")
                        .font(.callout).foregroundStyle(.secondary)
                } else if !outline.fields.isEmpty {
                    Text(outline.fields.map(\.0).joined(separator: "  ·  ")).foregroundStyle(.secondary).font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Picker("Note", selection: $noteType) { ForEach(Note.Kind.allCases, id: \.self) { Text($0.rawValue) } }
            }
            if let language = kind.projectLanguage {
                StarterPicker(language: language, selection: $template)
            }
            if kind == .manuscript {
                TextField("Author · optional", text: $author).field()
                LabeledText("Abstract · optional", $abstract, "State the problem, method and result. You can use LaTeX.", lines: 3)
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
        }.sheetSurface(kind.projectLanguage == nil ? 520 : 580).onAppear {
            focus = true
            if kind != .goal { goal = desk.goal }
            else if let focus = desk.navigation.current.focus { type = focus }
            subject = initialSubject ?? (desk.selected?.kind == .subject ? desk.selected?.id : desk.selected?.record.subjects.first)
        }
    }

    private func create() {
        guard let text = title.nonempty else { return }
        desk.attempt {
            var record = try Record.make(kind: kind, title: text, goal: goal, template: template,
                                         author: author, abstract: abstract)
            if kind == .goal { record.content = .goal(Goal(kind: type, parent: goal, objective: objective)) }
            if kind == .note {
                let original = model.flatMap { desk.state.current[$0] }
                record.content = .note(try outline.make(id: record.id, goal: goal, type: noteType, model: original))
            }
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
            ForEach(entries) { item in Text(mathLabel: item.title).tag(Optional(item.id)) }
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
    @State private var query: String
    init(_ initial: String = "") { _query = State(initialValue: initial) }

    @State private var results: SearchResults?
    @State private var status = ""
    @State private var literal = false
    @State private var scoped = false
    @State private var retry = 0
    @State private var request: UUID?
    @State private var failed = false
    @State private var displayedKey: [String] = []
    @FocusState private var focus: Bool

    private var entries: [Saved] { desk.state.active.filter { !scoped || $0.record.belongs(to: desk.goal) } }
    private var matches: [Saved] {
        Array(entries.filter { $0.matchesMetadata(query) }.prefix(10))
    }
    private var key: [String] {
        [query, String(literal), String(scoped), String(retry), String(desk.state.pending.count), String(desk.state.conflicts.count)]
            + entries.map { $0.revision + (desk.dirty.contains($0.id) ? "*" : "") }
    }
    private var shown: SearchResults? { displayedKey == key ? results : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "magnifyingglass").font(.title3).foregroundStyle(.secondary)
                TextField("Search titles, text, symbols and passages", text: $query).textFieldStyle(.plain).font(.title3)
                    .focused($focus).onSubmit {
                        if let match = matches.first { open(match) }
                        else if let first = shown?.passages.first { open(first) }
                    }
                Glyph("Close", "xmark.circle.fill") { desk.panel = nil }.keyboardShortcut(.cancelAction)
            }
            HStack {
                Toggle("Exact symbols", isOn: $literal).help("Scan up to 16 MiB of text and 128 MiB of originals for six seconds.")
                if desk.goal != nil { Toggle("Current goal", isOn: $scoped) }
                Spacer()
                Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                if failed && !literal {
                    Button("Retry") { failed = false; retry += 1 }
                    Button("Literal scan") { literal = true }
                }
            }
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if !matches.isEmpty {
                        Text(query.isEmpty ? "Recent" : "Titles, files and tags").subhead()
                        ForEach(matches) { item in EntryRow(item: item, detail: item.kind.label, action: { open(item) }) }
                    }
                    if let results = shown {
                        SectionTitle(results.engine, results.passages.count).padding(.top, 8)
                        ForEach(Array(results.passages.enumerated()), id: \.offset) { _, row in
                            Button { open(row) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(mathLabel: desk.state.caption(row.reference)).fontWeight(.medium).foregroundStyle(Color.jade)
                                    Text(verbatim: row.text).foregroundStyle(.secondary).lineLimit(3)
                                }.frame(maxWidth: .infinity, alignment: .leading).padding(6).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Divider()
                        }
                        if !results.unavailable.isEmpty {
                            DisclosureGroup("Incomplete coverage · \(results.unavailable.count)") {
                                Text(results.unavailable.joined(separator: "\n")).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }.frame(height: 414)
        }.sheetSurface(665).onAppear { focus = true }
            .task(id: key) { await search(key) }
            .onDisappear { request = nil }
    }

    @MainActor private func search(_ requestedKey: [String]) async {
        let ticket = UUID()
        request = ticket
        defer { if request == ticket { request = nil } }
        results = nil
        status = ""
        guard let library = desk.library, let text = query.nonempty else { return }
        if failed && !literal { status = "Passage search unavailable"; return }
        let snapshot = entries.filter { !desk.dirty.contains($0.id) }
        let pending = desk.state.pending.count + desk.state.conflicts.count + entries.count - snapshot.count
        let exact = literal
        do {
            try await Task.sleep(for: .milliseconds(230))
            status = exact ? "Scanning saved text…" : "Starting passage search…"
            let onProgress: @Sendable (String) -> Void = { message in
                Task { @MainActor in
                    if request == ticket { status = results == nil ? message : "Updating index · Partial results" }
                }
            }
            let onPartial: @Sendable (SearchResults) -> Void = { earlier in
                Task { @MainActor in
                    guard request == ticket, requestedKey == key else { return }
                    results = earlier
                    displayedKey = requestedKey
                    status = "Updating index · Partial results"
                }
            }
            let task = Task.detached(priority: .userInitiated) {
                try PassageSearch.run(text, library: library, entries: snapshot, literal: exact,
                                      pending: pending, progress: onProgress, partial: onPartial)
            }
            desk.jobs.append(Job(id: ticket, label: "Search", record: nil, cancel: { task.cancel() }))
            defer { desk.jobs.removeAll { $0.id == ticket } }
            let response = try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            try Task.checkCancellation()
            guard request == ticket, requestedKey == key else { return }
            results = response
            displayedKey = requestedKey
            if let message = response.message {
                failed = !exact
                status = message
            } else if response.coverage != .complete {
                status = "Partial · \(response.count) passages checked"
            } else if matches.isEmpty, response.passages.isEmpty {
                status = "No matches · \(response.count) passages checked"
            } else { status = "\(response.count) passages checked" }
        } catch {
            if !Task.isCancelled && request == ticket { status = error.localizedDescription; failed = !exact }
        }
    }

    func open(_ item: Saved) { desk.panel = nil; desk.visit(.item(item.id)) }
    func open(_ hit: Passage) { desk.follow(hit.reference) }
}
