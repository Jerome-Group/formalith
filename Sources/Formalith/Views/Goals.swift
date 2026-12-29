import SwiftUI

struct GoalPage: View {
    @EnvironmentObject var desk: Desk
    let item: Saved
    @Binding var goal: Goal
    @State private var section = "Overview"
    @State private var editing: UUID?
    @State private var newStep = ""
    private var sources: [Saved] { desk.state.records(.source, goal: item.id) }
    private var reviews: [ReviewStep] { desk.state.reviewSteps.filter { desk.state.current[$0.note]?.record.goals.contains(item.id) == true } }
    private var work: [Saved] {
        desk.state.active.filter { record in
            record.record.goals.contains(item.id) && ![.proposal, .relation, .annotation, .result].contains(record.kind)
        }.sorted { $0.record.priority(in: item.id) > $1.record.priority(in: item.id) }
    }

    var body: some View {
        PaperScroll {
            HStack {
                Badge(goal.kind.rawValue)
                if let id = desk.lastDocument, let last = desk.state.current[id], last.canPin {
                    Button { desk.visit(.item(id), goal: item.id) } label: {
                        Label("Resume “" + last.title.clipped(33) + "”", systemImage: "arrow.turn.down.right")
                    }.buttonStyle(.link).lineLimit(1)
                }
                if !goal.grouping.isEmpty { Text(goal.grouping).font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button { desk.visit(.map(item.id)) } label: { Label("Map", systemImage: "point.3.connected.trianglepath.dotted") }
                Button { desk.newChat() } label: { Label("New chat", systemImage: "bubble.left") }
            }
            TextField("Goal title", text: desk.binding(item, \.title), axis: .vertical).textFieldStyle(.plain).serif(28)
            Picker("Sections", selection: $section) {
                ForEach(["Overview", "Path", "Context", "Filing"], id: \.self) { Text($0) }
            }.pickerStyle(.segmented).labelsHidden()
            if !reviews.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Changed premises · \(reviews.count)", systemImage: "exclamationmark.triangle").fontWeight(.medium).foregroundStyle(Color.rust)
                    ForEach(reviews.prefix(3)) { review in
                        Button {
                            if let note = desk.state.current[review.note] { desk.visit(.item(note.id), anchor: note.reference(block: review.block)) }
                        } label: {
                            Text("\(desk.state.name(review.note)) · \(review.reason)").lineLimit(3).multilineTextAlignment(.leading)
                        }.buttonStyle(.link)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).tableSurface()
            }
            switch section {
            case "Path": path
            case "Context": context
            case "Filing": filing
            default: overview
            }
        }
    }

    private var overview: some View {
        Group {
            if goal.objective.isEmpty {
                LabeledText("Objective", $goal.objective, "What are you trying to understand or prove?", lines: 2)
            } else {
                MathPaper(goal.objective, size: 16, reading: true)
            }
            if let first = goal.path.first(where: { $0.stage == .reading }) ?? goal.path.first(where: { $0.stage == .next }) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(first.stage.rawValue).subhead()
                    Text(first.title).serif(19)
                    if !first.reason.isEmpty { Text(first.reason).lineSpacing(3) }
                    HStack {
                        if let source = first.source { ReferenceButton(ref: source) }
                        Spacer()
                        Button("Teach me") { start(first) }
                        Button("View path") { section = "Path" }
                    }
                }.padding(15).frame(maxWidth: .infinity, alignment: .leading).background(Color.chalk, in: RoundedRectangle(cornerRadius: 9))
            } else if goal.path.isEmpty {
                Button("Build a reading path") { section = "Path" }
            }
            if !goal.questions.isEmpty {
                SectionTitle("Open questions")
                MathPaper(goal.questions, size: 14, reading: true)
            }
            let children = desk.state.records(.goal).filter { $0.record.content.goal?.parent == item.id }
            if !children.isEmpty {
                SectionTitle("Subgoals", children.count)
                ForEach(children) { child in EntryRow(item: child, detail: child.record.text) }
            }
            HStack {
                SectionTitle("Work in this goal", work.count)
                Spacer()
                Button("Import…") { desk.chooseImport() }
                NewMenu(kinds: [.note, .exercise, .manuscript, .lean, .notebook, .python, .sage])
            }
            if work.isEmpty { Empty("Bring in your material", "Import a paper or start a note. You can use a source in more than one goal.", symbol: "books.vertical") }
            LazyVStack(spacing: 0) {
                ForEach(work) { entry in
                    EntryRow(item: entry, detail: entry.id == goal.primarySource ? "Main reference" : entry.kind.label, showDate: true)
                    Divider()
                }
            }
        }
    }

    private var context: some View {
        Group {
            Text("These fields follow this goal into each fresh chat. You can change direction at any time.").foregroundStyle(.secondary)
            LabeledText("Objective", $goal.objective, lines: 2)
            LabeledText("Notation and assumptions", $goal.notation, "Include any local conventions", lines: 3)
            Picker("Guided study record", selection: $goal.study) {
                Text("Automatic").tag(nil as UUID?)
                ForEach(desk.state.studyRecords(in: item.id)) { entry in Text(entry.title).tag(Optional(entry.id)) }
            }
            Text("Guided chats share a draft for this goal. Change the destination in a chat to keep that reading separate.")
                .font(.caption).foregroundStyle(.secondary)
            LabeledText("Your decisions", $goal.decisions, lines: 2)
            LabeledText("Progress", $goal.progress, lines: 3)
            LabeledText("Open questions", $goal.questions, lines: 3)
            LabeledText("Learning preferences", $goal.guidance, "How should the agent teach this topic?", lines: 2)
            Button("Preview context…") { desk.panel = .context }
        }
    }

    private var filing: some View {
        Group {
            Picker("Goal type", selection: $goal.kind) {
                ForEach(Goal.Kind.allCases, id: \.self) { Text($0.rawValue) }
            }
            RecordPicker(label: "Part of", entries: desk.state.records(.goal).filter { !desk.state.ancestry($0.id).contains(item.id) }, selection: $goal.parent)
            RecordPicker(label: "Main reference", entries: sources, selection: $goal.primarySource)
            HStack {
                LabeledText("Programme", $goal.programme)
                LabeledText("Year", $goal.year)
                LabeledText("Term", $goal.term)
            }
            Text("Programme, year and term are optional. Change the goal grouping in the workspace menu.").foregroundStyle(.secondary)
            MembershipPicker(item: item, type: .subject)
        }
    }

    private var path: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("A step can be discussed and still need work. Link particular pages and keep a reason for each choice.").foregroundStyle(.secondary)
            ForEach(Array(goal.path.enumerated()), id: \.element.id) { index, step in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(String(format: "%02d", index + 1)).font(.caption.monospaced()).foregroundStyle(Color.jade)
                        Text(step.title).fontWeight(.medium)
                        Spacer()
                        Menu {
                            ForEach(Milestone.Stage.allCases, id: \.self) { stage in Button(stage.rawValue) { change(step.id) { $0.stage = stage } } }
                        } label: { Badge(step.stage.rawValue, step.stage == .revisit ? .rust : .jade) }
                            .menuStyle(.borderlessButton).fixedSize()
                        Menu {
                            Button("Edit step") { editing = step.id }
                            Button("Move up") { move(step.id, by: -1) }.disabled(index == 0)
                            Button("Move down") { move(step.id, by: 1) }.disabled(index == goal.path.count - 1)
                            Divider()
                            Button("Remove step") { goal.path.removeAll { $0.id == step.id } }
                        } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    }
                    if editing == step.id {
                        LabeledText("Step", binding(step, \.title))
                        LabeledText("Why here", binding(step, \.reason))
                        HStack {
                            SourceMenu(sources: desk.state.records(.source)) { ref in change(step.id) { $0.source = ref } }
                            if step.source != nil { Button("Unlink") { change(step.id) { $0.source = nil } } }
                            Spacer()
                            Button("Done") { editing = nil }
                        }
                    } else if !step.reason.isEmpty { Text(step.reason).lineSpacing(3).foregroundStyle(.secondary) }
                    HStack {
                        if let ref = step.source { ReferenceButton(ref: ref) }
                        if step.author != "You" { Badge(step.author, .lake) }
                        Spacer()
                        Button("Teach me") { start(step) }
                    }
                }.tableSurface()
            }
            HStack {
                TextField("Add a step", text: $newStep).field().onSubmit { append() }
                Button("Add") { append() }.disabled(newStep.trimmed.isEmpty)
            }
            Button("Suggest a next step from my materials") {
                desk.mode = .teach
                desk.composer = "Use my current goal and unclear steps. Find the next useful passage in my materials and add one reading step with a reason and exact page."
                desk.inspector = .chat
                desk.inspect = true
            }.buttonStyle(.link)
        }
    }

    private func start(_ step: Milestone) {
        desk.attempt {
            change(step.id) { if $0.stage == .next { $0.stage = .reading } }
            try desk.flush()
            let ref = step.source ?? desk.state.current[item.id]?.ref ?? item.ref
            if step.source != nil { desk.follow(ref) }
            desk.askAbout(ref, "Teach me this step in the author’s order. Start by explaining why we need it.\n\n" + step.title, mode: .teach)
        }
    }

    private func append() {
        guard let text = newStep.nonempty else { return }
        let step = Milestone(title: text)
        goal.path.append(step)
        editing = step.id
        newStep = ""
    }
    private func change(_ id: UUID, _ work: (inout Milestone) -> Void) {
        if let index = goal.path.firstIndex(where: { $0.id == id }) { work(&goal.path[index]) }
    }
    private func move(_ id: UUID, by shift: Int) {
        guard let index = goal.path.firstIndex(where: { $0.id == id }), goal.path.indices.contains(index + shift) else { return }
        goal.path.swapAt(index, index + shift)
    }
    private func binding(_ step: Milestone, _ path: WritableKeyPath<Milestone, String>) -> Binding<String> {
        Binding(get: { (goal.path.first { $0.id == step.id } ?? step)[keyPath: path] },
                set: { value in change(step.id) { $0[keyPath: path] = value } })
    }
}

struct SourceMenu: View {
    @EnvironmentObject var desk: Desk
    let sources: [Saved]
    var select: (Reference) -> Void
    var body: some View {
        Menu("Link source") {
            if let ref = desk.clip { Button("Last selected passage") { select(ref) }; Divider() }
            ForEach(sources) { item in
                Menu(item.title) {
                    Button("Whole source") { select(item.ref) }
                    ForEach(item.record.content.source?.units ?? []) { unit in
                        Button("\(unit.title) · \(unit.label)") { select(item.reference(page: unit.first, unit: unit.id)) }
                    }
                }
            }
            if sources.isEmpty { Text("Import a source first") }
        }.fixedSize()
    }
}

struct SubjectPage: View {
    @EnvironmentObject var desk: Desk
    let item: Saved
    @Binding var subject: Subject
    @State private var query = ""
    @State private var catalog: MSCCatalog?
    @State private var loading = false

    var body: some View {
        PaperScroll {
            HStack {
                Badge(subject.code.nonempty ?? "Subject")
                Spacer()
                Button("Attention map") { desk.visit(.map(item.id)) }
                Button("Add subfield…") { desk.panel = .create(.subject) }
            }
            TextField("Subject", text: desk.binding(item, \.title)).textFieldStyle(.plain).serif(27)
            LabeledText("Overview", $subject.overview, lines: 2)
            RecordPicker(label: "Parent", entries: desk.state.records(.subject).filter { !desk.state.ancestry($0.id).contains(item.id) }, selection: $subject.parent)
            HStack {
                LabeledText("MSC2020", $subject.code, "Optional subject code")
                Button(loading ? "Loading…" : "Browse catalogue") { load() }.disabled(loading)
            }
            if let catalog {
                TextField("Find a subject by name or code", text: $query).field()
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(catalog.search(query.nonempty ?? item.title, limit: 8)) { entry in
                        Button("\(entry.code)  \(entry.title)") { subject.code = entry.code }.buttonStyle(.link).help(entry.description)
                    }
                    Link(MSCCatalog.attribution, destination: MSCCatalog.source).font(.caption)
                }
            }
            let related = desk.state.active.filter { $0.record.subjects.contains(item.id) || $0.record.content.subject?.parent == item.id }
            SectionTitle("Filed here", related.count)
            LazyVStack {
                ForEach(related) { record in EntryRow(item: record, detail: record.kind.label) }
            }
        }
    }

    private func load() {
        loading = true
        desk.perform("Load MSC2020") { _ in
            defer { loading = false }
            catalog = try await MSCCatalog.load()
        }
    }
}

struct ExercisePage: View {
    @EnvironmentObject var desk: Desk
    var item: Saved
    @Binding var exercise: Exercise
    @State private var draft = ""
    @State private var hint = 0
    @State private var reveal = false
    @State private var editing = false
    @State private var newHint = ""

    var body: some View {
        PaperScroll {
            HStack {
                Badge(exercise.open ? "Open problem" : "Closed")
                if let ref = exercise.source { ReferenceButton(ref: ref) }
                Spacer()
                Button(editing ? "Done" : "Edit exercise") { editing.toggle() }
            }
            TextField("Exercise title", text: desk.binding(item, \.title), axis: .vertical).textFieldStyle(.plain).serif(26)
            if editing || exercise.prompt.isEmpty {
                LabeledText("Question", $exercise.prompt, lines: 3)
                SourceMenu(sources: desk.state.records(.source)) { exercise.source = $0 }
                ForEach(exercise.hints.indices, id: \.self) { index in
                    HStack {
                        LabeledText("Hint \(index + 1)", $exercise.hints[index])
                        Glyph("Remove hint", "minus.circle") { exercise.hints.remove(at: index) }
                    }
                }
                HStack {
                    TextField("New hint", text: $newHint).field()
                    Button("Add hint") { exercise.hints.append(newHint); newHint = "" }.disabled(newHint.trimmed.isEmpty)
                }
                LabeledText("Solution", $exercise.solution, lines: 3)
            } else {
                MathPaper(exercise.prompt, size: 16, reading: true)
                ForEach(Array(exercise.hints.prefix(hint).enumerated()), id: \.offset) { _, text in MathPaper(text).tableSurface() }
                HStack {
                    if hint < exercise.hints.count { Button("Next hint") { hint += 1 } }
                    Button("Ask for a hint") { ask("Give one hint. Keep the conclusion for me to work out.", mode: .hint) }
                    if !exercise.solution.isEmpty { Button(reveal ? "Hide solution" : "Show solution") { reveal.toggle() } }
                }
                if reveal { MathPaper(exercise.solution, size: 14, reading: true).tableSurface() }
                Divider()
                LabeledText("Your attempt", $draft, "Write an argument with Markdown and LaTeX", lines: 5)
                HStack {
                    Button("Save attempt") {
                        exercise.attempts.append(.init(work: draft))
                        draft = ""
                    }.disabled(draft.trimmed.isEmpty)
                    Button("Check my reasoning") { ask("Check this argument and locate the first gap.\n" + draft, mode: .proof) }
                    Spacer()
                    Button(exercise.open ? "Close problem" : "Reopen") { exercise.open.toggle() }
                }
                ForEach(exercise.attempts.reversed()) { attempt in
                    VStack(alignment: .leading, spacing: 7) {
                        Text(attempt.date, style: .date).subhead()
                        MathPaper(attempt.work)
                        if !attempt.feedback.isEmpty { Text(attempt.feedback) }
                        Button("Continue this attempt") { draft = attempt.work }.buttonStyle(.link)
                    }.tableSurface()
                }
            }
        }
    }

    private func ask(_ text: String, mode: TutorMode) {
        desk.attempt {
            try desk.flush()
            let current = try desk.store().get(item.id)
            desk.askAbout(current.reference(quote: exercise.prompt), text, mode: mode)
        }
    }
}
