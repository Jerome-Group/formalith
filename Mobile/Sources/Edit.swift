import SwiftUI

struct EditRecord: View {
    @Environment(MobileWorkspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @State private var draft: RecordDraft
    @State private var tags: String
    @State private var showDiscard = false
    @State private var error: String?
    @State private var question = ""
    @State private var abstract = ""
    @State private var introduction = ""
    @State private var author = ""
    @State private var template: ProjectTemplate?
    @State private var pendingTemplate: ProjectTemplate?
    private let newProject: Project.Kind?
    private var newPaper: Bool { newProject == .manuscript }
    private var title: String {
        if draft.heads != nil { return "Resolve changes" }
        let kind = draft.record.kind
        return (draft.base == nil ? "New " : "Edit ") + (kind == .manuscript ? "paper" : kind.label)
    }
    private let original: RecordDraft

    init(draft: RecordDraft) {
        original = draft
        if draft.base == nil, draft.heads == nil, let project = draft.record.content.project,
           project == Project.starter(project.language, title: "") {
            newProject = project.language
        } else { newProject = nil }
        _draft = State(initialValue: draft)
        _tags = State(initialValue: draft.record.tags.joined(separator: ", "))
    }

    var body: some View {
        NavigationStack {
            Form {
                if let error {
                    Section { Text(error).foregroundStyle(.red).textSelection(.enabled) }
                }
                Section {
                    TextField(draft.record.kind == .goal ? "What do you want to understand?" : "Title", text: $draft.record.title, axis: .vertical)
                        .lineLimit(1...4).accessibilityIdentifier("record-title")
                    if newPaper { TextField("Author · optional", text: $author) }
                    TextField("Tags, separated by commas", text: $tags)
                        .textInputAutocapitalization(.never)
                } footer: {
                    if draft.base == nil {
                        switch draft.record.kind {
                        case .goal: Text("A goal brings your reading path, chats and notes together. You can file it under a subject.")
                        case .subject: Text("Subjects group related work. Choose a parent subject to make a subfield.")
                        case .manuscript: Text("Use LaTeX in either section. Build the PDF on a connected Mac.")
                        default: EmptyView()
                        }
                    }
                }
                if let newProject {
                    StarterPicker(language: newProject, selection: Binding(get: { template }, set: { option in
                        if let option { choose(option, language: newProject) }
                    }))
                }
                if draft.record.kind == .goal { filing }
                fields
                if draft.record.kind != .goal { filing }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.paper)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if changed { showDiscard = true } else { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(draft.heads == nil ? "Save" : "Resolve", action: save)
                        .disabled(workspace.busy || draft.record.title.nonempty == nil)
                }
            }
            .confirmationDialog("Discard this draft?", isPresented: $showDiscard, titleVisibility: .visible) {
                Button("Discard changes", role: .destructive) { dismiss() }
            }
        }
        .interactiveDismissDisabled(changed)
        .confirmationDialog("Replace your unsaved code with this template?", isPresented: Binding(
            get: { pendingTemplate != nil }, set: { if !$0 { pendingTemplate = nil } }
        ), presenting: pendingTemplate) { choice in
            Button("Replace code", role: .destructive) {
                if let newProject { choose(choice, language: newProject, confirmed: true) }
            }
            Button("Keep editing", role: .cancel) { pendingTemplate = nil }
        }
    }

    private func choose(_ choice: ProjectTemplate, language: Project.Kind, confirmed: Bool = false) {
        let previous = template ?? language.starters[0]
        guard previous != choice else { return }
        do {
            if language != .manuscript {
                let before = try previous.make(language, title: "")
                guard confirmed || draft.record.content.project == before else {
                    pendingTemplate = choice
                    return
                }
                draft.record.content = .project(try choice.make(language, title: ""))
            }
            template = choice
        } catch { self.error = error.localizedDescription }
    }

    private var changed: Bool {
        draft.record != original.record || abstract.nonempty != nil || introduction.nonempty != nil ||
            author.nonempty != nil || question.nonempty != nil || tags != original.record.tags.joined(separator: ", ")
    }

    private func save() {
        var record = draft.record
        if let text = question.nonempty, case .conversation(var chat) = record.content {
            chat.turns.append(Turn(mode: chat.mode, question: text, status: .finished, chatID: record.id))
            record.content = .conversation(chat)
        }
        record.title = record.title.trimmed
        if newPaper {
            do {
                record.content = .project(try (template ?? .formalith).make(.manuscript, title: record.title,
                    author: author, abstract: abstract, introduction: introduction))
            } catch { self.error = error.localizedDescription; return }
        }
        record.tags = Array(Set(tags.split(separator: ",").compactMap { String($0).nonempty })).sorted()
        if draft.heads == nil, draft.base != nil, record == original.record { dismiss(); return }
        Task {
            if await workspace.run({
                try await workspace.disk.save(record, base: draft.base, resolving: draft.heads)
            }) {
                dismiss()
            } else if let message = workspace.alert {
                error = message
                workspace.alert = nil
            }
        }
    }

    @ViewBuilder
    private var fields: some View {
        switch draft.record.content {
        case .note(let note):
            let value = lens(note, wrap: Content.note) { if case .note(let value) = $0 { value } else { nil } }
            NoteFields(note: value)
        case .goal(let goal):
            let value = lens(goal, wrap: Content.goal) { if case .goal(let value) = $0 { value } else { nil } }
            GoalFields(goal: value, nested: workspace.state.records(.goal).filter { !workspace.state.ancestry($0.id).contains(draft.record.id) },
                       sources: workspace.state.records(.source))
        case .project where newPaper:
            Section("Abstract · optional") {
                LongField("State the problem, method and result.", $abstract)
            }
            Section("Introduction") {
                LongField("Begin with a question or example.", $introduction)
            }
        case .project(let project):
            let value = lens(project, wrap: Content.project) { if case .project(let value) = $0 { value } else { nil } }
            ProjectFields(project: value)
        case .conversation(let chat):
            let value = lens(chat, wrap: Content.conversation) { if case .conversation(let value) = $0 { value } else { nil } }
            DialogueFields(chat: value, question: $question)
        case .annotation(let mark):
            let value = lens(mark, wrap: Content.annotation) { if case .annotation(let value) = $0 { value } else { nil } }
            Section("Annotation") {
                LongField("Idea", value.idea)
                LongField("Question", value.question)
                LongField("Saved answer", value.answer)
            }
        case .source(let source):
            let value = lens(source, wrap: Content.source) { if case .source(let value) = $0 { value } else { nil } }
            Section("Bibliography") {
                Picker("Kind", selection: value.type) {
                    ForEach(Source.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                TextField("Authors", text: value.authors)
                TextField("Year", text: value.year).keyboardType(.numberPad)
                TextField("Edition", text: value.edition)
                TextField("Publisher", text: value.publisher)
                TextField("DOI", text: value.doi).textInputAutocapitalization(.never)
                TextField("URL", text: value.url).keyboardType(.URL).textInputAutocapitalization(.never)
                LongField("Abstract", value.abstract)
                TextField("Licence", text: value.licence)
            }
            if source.pages > 0 {
                Section("Reading units") {
                    ForEach(value.units) { $unit in
                        TextField("Unit title", text: $unit.title)
                        Stepper("First page: \(unit.first)", value: $unit.first, in: 1...max(unit.last, 1))
                        Stepper("Last page: \(unit.last)", value: $unit.last, in: min(unit.first, source.pages)...source.pages)
                    }
                    .onDelete { value.units.wrappedValue.remove(atOffsets: $0) }
                    Button("Add reading unit", systemImage: "plus") {
                        value.units.wrappedValue.append(SourceUnit(title: "", first: 1, last: source.pages))
                    }
                }
            }
        case .subject(let subject):
            let value = lens(subject, wrap: Content.subject) { if case .subject(let value) = $0 { value } else { nil } }
            Section("Subject") {
                TextField("MSC code (optional)", text: value.code)
                Picker("Parent subject", selection: value.parent) {
                    Text("None").tag(nil as UUID?)
                    ForEach(workspace.state.records(.subject).filter { !workspace.state.ancestry($0.id).contains(draft.record.id) }) {
                        Text(mathLabel: $0.title).tag(Optional($0.id))
                    }
                }
                LongField("Overview", value.overview)
            }
        case .exercise(let exercise):
            let value = lens(exercise, wrap: Content.exercise) { if case .exercise(let value) = $0 { value } else { nil } }
            Section("Exercise") {
                LongField("Prompt", value.prompt)
                LongField("Solution", value.solution)
                Toggle("Open exercise", isOn: value.open)
            }
        case .relation(let relation):
            let value = lens(relation, wrap: Content.relation) { if case .relation(let value) = $0 { value } else { nil } }
            Section("Connection") {
                Picker("Relation", selection: value.kind) {
                    ForEach(Relation.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                LongField("Reason", value.reason)
                Toggle("Tentative", isOn: value.tentative)
            }
        case .result, .proposal:
            EmptyView()
        }
    }

    @ViewBuilder
    private var filing: some View {
        let goals = [.subject, .goal].contains(draft.record.kind) ? [] : workspace.state.records(.goal)
        let subjects = draft.record.kind == .subject ? [] : workspace.state.records(.subject)
        if !goals.isEmpty || !subjects.isEmpty || draft.record.archived {
            Section("Filing") {
                if !goals.isEmpty {
                    DisclosureGroup(membershipTitle("Goals", ids: draft.record.goals)) {
                        ForEach(goals) { value in Toggle(MathLabel.plain(value.title), isOn: membership(value.id, field: $draft.record.goals)) }
                    }
                }
                if !subjects.isEmpty {
                    DisclosureGroup(membershipTitle("Subjects", ids: draft.record.subjects)) {
                        ForEach(subjects) { value in Toggle(MathLabel.plain(value.title), isOn: membership(value.id, field: $draft.record.subjects)) }
                    }
                }
                if draft.base != nil { Toggle("Archived", isOn: $draft.record.archived) }
            }
        } else if draft.base != nil {
            Section("Filing") { Toggle("Archived", isOn: $draft.record.archived) }
        }
    }

    private func membershipTitle(_ label: String, ids: [UUID]) -> String {
        let selected = ids.compactMap { workspace.state.current[$0]?.record.displayTitle }
        if selected.isEmpty { return label }
        return label + " · " + MathLabel.plain(selected.joined(separator: ", "))
    }

    private func membership(_ id: UUID, field: Binding<[UUID]>) -> Binding<Bool> {
        Binding(get: { field.wrappedValue.contains(id) }, set: { added in
            if added { if !field.wrappedValue.contains(id) { field.wrappedValue.append(id) } }
            else { field.wrappedValue.removeAll { $0 == id } }
        })
    }

    private func lens<Value>(_ value: Value, wrap: @escaping (Value) -> Content,
                             unwrap: @escaping (Content) -> Value?) -> Binding<Value> {
        Binding(get: { unwrap(draft.record.content) ?? value }, set: { draft.record.content = wrap($0) })
    }
}

private struct LongField: View {
    let label: String
    @Binding var text: String

    init(_ label: String, _ text: Binding<String>) {
        self.label = label
        _text = text
    }

    var body: some View {
        TextField(label, text: $text, axis: .vertical).lineLimit(3...12)
    }
}

private struct NoteFields: View {
    @Binding var note: Note
    @State private var preview = false

    var body: some View {
        Section("Note") {
            Picker("Kind", selection: $note.type) {
                ForEach(Note.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Toggle("Draft", isOn: $note.draft)
            Button("Preview", systemImage: "eyes") { preview = true }
        }
        ForEach($note.blocks) { $block in
            Section {
                Picker("Section type", selection: $block.role) {
                    ForEach(Block.Role.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                if block.role == .equation || block.role == .code {
                    SourceEditor(text: $block.text, language: block.role.editorLanguage, label: "Section text")
                        .frame(minHeight: 130)
                } else {
                    TextEditor(text: $block.text).font(.body).frame(minHeight: 115).accessibilityLabel("Section text")
                }
                if let index = note.blocks.firstIndex(where: { $0.id == block.id }) {
                    HStack {
                        Button("Move earlier", systemImage: "arrow.up") { note.blocks.swapAt(index, index - 1) }
                            .labelStyle(.iconOnly).disabled(index == 0)
                        Button("Move later", systemImage: "arrow.down") { note.blocks.swapAt(index, index + 1) }
                            .labelStyle(.iconOnly).disabled(index == note.blocks.count - 1)
                        Spacer()
                        Button("Remove section", systemImage: "trash", role: .destructive) {
                            note.blocks.removeAll { $0.id == block.id }
                        }.labelStyle(.iconOnly).disabled(note.blocks.count < 2)
                    }.buttonStyle(.bordered)
                }
            }
        }
        Section {
            Menu("Add section", systemImage: "plus.circle") {
                ForEach(Block.Role.allCases, id: \.self) { role in
                    Button(role.rawValue) { note.blocks.append(Block(role: role)) }
                }
            }
        }
        .sheet(isPresented: $preview) {
            NavigationStack {
                Page { MathText(parts: note.blocks.map(MathPart.init)) }
                    .navigationTitle("Note preview")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { preview = false } } }
            }
        }
    }
}

private struct GoalFields: View {
    @Binding var goal: Goal
    let nested: [Saved]
    let sources: [Saved]

    var body: some View {
        Section("Goal") {
            Picker("Kind", selection: $goal.kind) {
                ForEach(Goal.Kind.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if goal.kind == .course { Subtitle("Give each lecture, tutorial or past paper one step. Its questions and follow-ups stay in one chat.") }
            Picker("Parent goal", selection: $goal.parent) {
                Text("None").tag(nil as UUID?)
                ForEach(nested) { Text(mathLabel: $0.title).tag(Optional($0.id)) }
            }
            Picker("Main reference", selection: $goal.primarySource) {
                Text("None").tag(nil as UUID?)
                ForEach(sources) { Text(mathLabel: $0.title).tag(Optional($0.id)) }
            }
            LongField("Objective", $goal.objective)
            DisclosureGroup("Progress and context") {
                LongField("Progress", $goal.progress)
                LongField("Notation", $goal.notation)
                LongField("Decisions", $goal.decisions)
                LongField("Open questions", $goal.questions)
            }
        }
        Section("Learning path") {
            ForEach($goal.path) { $milestone in
                TextField("Milestone", text: $milestone.title)
                Picker("Stage", selection: $milestone.stage) {
                    ForEach(Milestone.Stage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                TextField("Why this step matters", text: $milestone.reason, axis: .vertical)
            }
            .onDelete { goal.path.remove(atOffsets: $0) }
            Button("Add milestone", systemImage: "plus") { goal.path.append(Milestone(title: "")) }
        }
        Section {
            DisclosureGroup("Course details") {
                TextField("Programme", text: $goal.programme)
                TextField("Year", text: $goal.year)
                TextField("Term", text: $goal.term)
            }
        }
    }
}

private struct DialogueFields: View {
    @Binding var chat: Dialogue
    @Binding var question: String

    var body: some View {
        Section {
            Picker("Mode", selection: $chat.mode) {
                ForEach(TutorMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            if let turn = chat.turns.last { Subtitle("Last saved question: " + turn.question.clipped(110)) }
            LongField("Question for next time", $question)
            DictationButton(draft: $question)
        } header: {
            Text("Conversation")
        } footer: {
            Text("Questions are saved locally. Open the conversation on your desktop for agent work.")
        }
    }
}
