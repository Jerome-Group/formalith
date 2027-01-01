import SwiftUI

struct GoalPage: View {
    @EnvironmentObject var desk: Desk
    let item: Saved
    @Binding var goal: Goal
    @State private var section = "Overview"
    @State private var editing: UUID?
    @State private var more = false
    @State private var newStep = ""
    private var sources: [Saved] { GoalMaterials(item, in: desk.state).sources }
    private var reviews: [ReviewStep] { desk.state.reviewSteps.filter { desk.state.current[$0.note]?.record.goals.contains(item.id) == true } }
    private var work: [Saved] {
        desk.state.active.filter { record in
            record.record.goals.contains(item.id) && ![.proposal, .relation, .annotation, .result].contains(record.kind)
        }.sorted { $0.record.priority(in: item.id) > $1.record.priority(in: item.id) }
    }

    var body: some View {
        ScrollViewReader { reader in
            page.onChange(of: desk.location.anchor, initial: true) { _, ref in
                guard ref?.record == item.id, let key = ref?.block, goal.path.contains(where: { $0.id == key }) else { return }
                section = "Path"
                DispatchQueue.main.async { reader.scrollTo(key, anchor: .center) }
            }
        }
    }

    private var page: some View {
        PaperScroll {
            HStack {
                Badge(goal.kind.rawValue)
                if let id = desk.lastDocument, let last = desk.state.current[id], last.canPin {
                    Button { desk.visit(.item(id), goal: item.id) } label: {
                        Label("Resume “" + MathLabel.plain(last.title).clipped(33) + "”", systemImage: "arrow.turn.down.right")
                    }.buttonStyle(.link).lineLimit(1)
                }
                if !goal.grouping.isEmpty { Text(goal.grouping).font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Button { desk.visit(.map(item.id)) } label: { Label("Map", systemImage: "point.3.connected.trianglepath.dotted") }
                Button { desk.newChat() } label: { Label("New chat", systemImage: "bubble.left") }
            }
            TextField("Goal title", text: desk.binding(item, \.title), axis: .vertical).textFieldStyle(.plain).serif(28)
            UsageLine(scope: item.id, title: "Goal")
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
                            Text(mathLabel: "\(desk.state.name(review.note)) · \(review.reason)").lineLimit(3).multilineTextAlignment(.leading)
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
        let guide = desk.overview.courses[item.id]
        let other = work.filter { guide == nil || (guide?.represented.contains($0.id) != true && $0.id != goal.syllabus?.record) }
        return Group {
            if goal.objective.isEmpty {
                LabeledText("Objective", $goal.objective, "What are you trying to understand or prove?", lines: 2)
            } else {
                MathPaper(goal.objective, size: 16, reading: true)
            }
            if let first = item.resumeStep(in: desk.state) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(guide?.current?.label ?? first.stage.rawValue).subhead()
                    Text(mathLabel: first.title).serif(19)
                    if !first.reason.isEmpty { Text(first.reason).lineSpacing(3) }
                    HStack {
                        if let source = first.source { ReferenceButton(ref: source, title: "Read") }
                        Spacer()
                        teach(first)
                        Button("View path") { section = "Path" }
                    }
                    if guide == nil { exercises(ReadingExercises(desk.state, goal: item.id).at(first.source)) }
                }.padding(15).frame(maxWidth: .infinity, alignment: .leading).background(Color.chalk, in: RoundedRectangle(cornerRadius: 9))
            } else if goal.path.isEmpty {
                Button("Build a reading path") { section = "Path" }
            }
            if let guide {
                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle("Course outline", guide.rows.count)
                    Text(guide.summary).foregroundStyle(.secondary).monospacedDigit()
                    MacCourseRows(guide: guide, item: item)
                }
            }
            if !goal.questions.isEmpty {
                SectionTitle("Open questions")
                MathPaper(goal.questions, size: 14, reading: true)
            }
            let children = desk.state.records(.goal).filter { $0.record.content.goal?.parent == item.id }
            if !children.isEmpty {
                SectionTitle("Subgoals")
                ForEach(children) { child in EntryRow(item: child, detail: child.record.text) }
            }
            HStack {
                SectionTitle(guide == nil ? "Work in this goal" : "Other materials", other.count)
                Spacer()
                Button("Import…") { desk.chooseImport() }
                NewMenu(kinds: [.note, .exercise, .manuscript, .lean, .notebook, .python, .sage])
            }
            if work.isEmpty && guide == nil { Empty("Bring in your material", "Import a paper or start a note. You can use a source in more than one goal.", symbol: "books.vertical") }
            if let syllabus = goal.syllabus, guide != nil { ReferenceButton(ref: syllabus, title: "Syllabus") }
            LazyVStack(spacing: 0) {
                ForEach(other.prefix(guide == nil || more ? other.count : 5)) { entry in
                    EntryRow(item: entry, detail: entry.id == goal.primarySource ? "Main reference" : entry.kind.label, showDate: true)
                    Divider()
                }
                if guide != nil && other.count > 5 {
                    Button(more ? "Show less" : "Show all \(other.count) materials") { more.toggle() }
                        .buttonStyle(.link).padding(.top, 10)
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
                ForEach(desk.state.studyRecords(in: item.id)) { entry in Text(mathLabel: entry.title).tag(Optional(entry.id)) }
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
            if goal.kind == .course { Text("Give each lecture, tutorial or past paper one step. Its questions and follow-ups stay in one chat.").foregroundStyle(.secondary) }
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

    @ViewBuilder private func exercises(_ items: [Saved]) -> some View {
        ForEach(items) { exercise in
            Button {
                desk.visit(.item(exercise.id), goal: item.id)
            } label: {
                Label(MathLabel.plain(exercise.title), systemImage: "checklist").lineLimit(2)
            }.buttonStyle(.link).accessibilityLabel("Practice · " + exercise.title)
        }
    }

    private var path: some View {
        let practice = ReadingExercises(desk.state, goal: item.id)
        let reason = goal.sharedReason
        let shared = goal.sharedReading.flatMap { ref in
            desk.state.current[ref.record]?.revision == ref.revision ? ref : nil
        }
        return VStack(alignment: .leading, spacing: 15) {
            HStack {
                Button("Build from chapters and lectures…") {
                    desk.attempt { try desk.flush(); desk.panel = .readingPath(try desk.store().get(item.id)) }
                }
                Spacer()
                SourceMenu(sources: desk.state.records(.source), title: "Syllabus") { ref in
                    goal.syllabus = ref
                    if goal.syllabusUse == nil { goal.syllabusUse = "Compare the order of topics with my chosen readings." }
                }
            }
            if let syllabus = goal.syllabus {
                HStack {
                    ReferenceButton(ref: syllabus)
                    Spacer()
                    Button("Remove syllabus") { goal.syllabus = nil; goal.syllabusUse = nil }
                }
                LabeledText("How to use this syllabus", Binding(get: { goal.syllabusUse ?? "" }, set: { goal.syllabusUse = $0 }),
                            "For example, suggest background for the lecturer’s examples.", lines: 2)
            }
            if goal.path.isEmpty {
                Text("Link a main reading and up to three companions.").foregroundStyle(.secondary)
            }
            if let shared { ReferenceButton(ref: shared) }
            if let reason { Text(reason).lineSpacing(3).foregroundStyle(.secondary) }
            ForEach(Array(goal.path.enumerated()), id: \.element.id) { index, step in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(String(format: "%02d", index + 1)).font(.caption.monospaced()).foregroundStyle(Color.jade)
                        Text(mathLabel: step.title).fontWeight(.medium)
                        Spacer()
                        Menu {
                            ForEach(Milestone.Stage.allCases, id: \.self) { stage in Button(stage.rawValue) { change(step.id) { $0.stage = stage } } }
                        } label: {
                            let later = step.stage == .next && desk.overview.courses[item.id].map { $0.current?.id != step.id } == true
                            Badge(later ? "Planned" : step.stage.rawValue, step.stage == .revisit ? .rust : .jade)
                        }
                            .menuStyle(.borderlessButton).fixedSize()
                        Menu {
                            Button("Edit step") { editing = step.id }
                            Button("Move up") { move(step.id, by: -1) }.disabled(index == 0)
                            Button("Move down") { move(step.id, by: 1) }.disabled(index == goal.path.count - 1)
                            Divider()
                            Button("Remove step") { goal.path.removeAll { $0.id == step.id } }
                        } label: { MenuGlyph("Step actions", "ellipsis") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    }
                    if editing == step.id {
                        LabeledText("Step", binding(step, \.title))
                        LabeledText("Why here", binding(step, \.reason))
                        HStack {
                            SourceMenu(sources: desk.state.records(.source)) { ref in
                                change(step.id) { value in
                                    value.source = ref
                                    value.companions?.removeAll { $0 == ref }
                                }
                            }
                            if step.source != nil {
                                SourceMenu(sources: desk.state.records(.source), title: "Add companion") { ref in
                                    guard ref != step.source, !(step.companions ?? []).contains(ref) else { return }
                                    change(step.id) { $0.companions = (step.companions ?? []) + [ref] }
                                }.disabled((step.companions ?? []).count >= 3)
                                Button("Unlink") { change(step.id) { $0.source = nil; $0.companions = nil } }
                            }
                            Spacer()
                            Button("Done") { editing = nil }
                        }
                        if goal.kind == .course {
                            ReadingListEditor(list: step.assignments ?? []) { list in
                                change(step.id) { $0.assignments = list.isEmpty ? nil : list }
                            }
                        }
                    } else if reason == nil, !step.reason.isEmpty {
                        Text(step.reason).lineSpacing(3).foregroundStyle(.secondary)
                    }
                    HStack {
                        if let ref = step.source { ReferenceButton(ref: ref, title: shared == nil ? nil : "Read") }
                        if step.author != "You" { Badge(step.author, .lake) }
                        Spacer()
                        teach(step)
                    }
                    exercises(practice.at(step.source))
                    ForEach(step.companions ?? [], id: \.self) { reading in
                        HStack {
                            Image(systemName: "plus").font(.caption2).foregroundStyle(.secondary)
                            ReferenceButton(ref: reading)
                            Spacer()
                            if editing == step.id {
                                Glyph("Remove companion", "minus.circle") { change(step.id) { $0.companions?.removeAll { $0 == reading } } }
                            }
                        }
                    }
                }.tableSurface()
                    .overlay {
                        if desk.location.anchor?.block == step.id {
                            RoundedRectangle(cornerRadius: 9).stroke(Color.jade, lineWidth: 1.2)
                        }
                    }
                    .id(step.id)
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

    @ViewBuilder private func teach(_ step: Milestone) -> some View {
        if goal.kind == .course {
            CourseChatButton(item: item, step: step)
        } else {
            Button("Teach me") { start(step) }
        }
    }

    private func start(_ step: Milestone) {
        desk.attempt {
            change(step.id) { if $0.stage == .next { $0.stage = .reading } }
            try desk.flush()
            let ref = step.source ?? desk.state.current[item.id]?.ref ?? item.ref
            desk.askAbout(ref, "Teach me this step in the author’s order. Start by explaining why we need it.\n\n" + step.title, mode: .teach)
            if step.source != nil { desk.follow(ref, in: item.id) }
            desk.readAlong = step.companions ?? []
            for reading in desk.readAlong { desk.excludedContext.remove(reading.record) }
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
    var title = "Link source"
    var select: (Reference) -> Void

    var body: some View {
        let last = desk.clip.flatMap { ref in title == "Link source" || sources.contains(where: { $0.id == ref.record }) ? ref : nil }
        if sources.isEmpty && last == nil {
            Button("Import source…", systemImage: "square.and.arrow.down") { desk.chooseImport() }
        } else {
            Menu(title) {
                if let last {
                    Button("Last selected passage") { select(last) }
                    Divider()
                }
                ForEach(sources) { item in
                    if let units = item.record.content.source?.units, !units.isEmpty {
                        Menu(MathLabel.plain(item.title)) {
                            Button("Whole source") { select(item.ref) }
                            ForEach(units) { unit in
                                Button(MathLabel.plain("\(unit.title) · \(unit.label)")) { select(item.reference(page: unit.first, unit: unit.id)) }
                            }
                        }
                    } else {
                        Button(MathLabel.plain(item.title)) { select(item.ref) }
                    }
                }
                Divider()
                Button("Import source…") { desk.chooseImport() }
            }.fixedSize()
        }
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
                Button("Connections") { desk.visit(.map(item.id)) }
                Button("New goal…") { desk.panel = .create(.goal, subject: item.id) }.buttonStyle(.borderedProminent)
                Button("Add subfield…") { desk.panel = .create(.subject, subject: item.id) }
            }
            TextField("Subject", text: desk.binding(item, \.title)).textFieldStyle(.plain).serif(27)
            UsageLine(scope: item.id, title: subject.parent == nil ? "Subject" : "Subfield")
            if let summary = subject.overview.nonempty {
                Text(mathLabel: summary).foregroundStyle(.secondary).textSelection(.enabled)
            }
            DisclosureGroup("Edit subject details") {
                VStack(alignment: .leading, spacing: 12) {
                    LabeledText("Overview", $subject.overview, lines: 2)
                    RecordPicker(label: "Parent", entries: desk.state.records(.subject).filter { !desk.state.ancestry($0.id).contains(item.id) }, selection: $subject.parent)
                    HStack {
                        LabeledText("MSC2020", $subject.code, "Optional subject code")
                        Button(loading ? "Loading…" : "Browse catalogue") { load() }.disabled(loading)
                    }
                    if let catalog {
                        TextField("Find a subject by name or code", text: $query).field()
                        ForEach(catalog.search(query.nonempty ?? item.title, limit: 8)) { entry in
                            Button("\(entry.code)  \(entry.title)") { subject.code = entry.code }.buttonStyle(.link).help(entry.description)
                        }
                        Link(MSCCatalog.attribution, destination: MSCCatalog.source).font(.caption)
                    }
                }.padding(.vertical, 10)
            }
            let children = desk.overview.subjects.filter { $0.subject.record.content.subject?.parent == item.id }
            let filed = desk.overview.subjects.first { $0.id == item.id }?.contents ?? []
            if children.isEmpty && filed.isEmpty {
                Empty("Start a goal in this subject", "A goal groups your reading, questions and notes. Add a subfield to divide a broad subject.", symbol: "folder")
            }
            if !children.isEmpty {
                SectionTitle("Subfields", children.count)
                LazyVStack(spacing: 0) {
                    ForEach(children) { child in
                        EntryRow(item: child.subject, detail: child.contents.map { $0.kind.summary($0.rows.count) }.joined(separator: " · "))
                        Divider()
                    }
                }
            }
            ForEach(filed, id: \.kind) { group in
                SectionTitle(group.kind.rawValue, group.rows.count)
                LazyVStack(spacing: 0) {
                    ForEach(group.rows) { record in
                        EntryRow(item: record, detail: record.record.content.goal?.resumeStep?.title ?? record.kind.label, showDate: true)
                        Divider()
                    }
                }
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

struct MacCourseRows: View {
    @EnvironmentObject private var desk: Desk
    let guide: CourseGuide
    let item: Saved

    var body: some View {
        CourseRows(guide: guide, state: desk.state, open: { desk.openReference($0) }, study: { step, reading in
            desk.attempt { try desk.prepareAssignment(reading, goal: item.id, step: step.id) }
        }) { step in
            CourseChatButton(item: item, step: step).buttonStyle(ActionStyle())
        } reading: { ref in
            ReferenceButton(ref: ref)
        } work: { entry in
            Button { desk.follow(entry.ref, in: item.id) } label: {
                Label(MathLabel.plain(entry.title), systemImage: entry.kind.symbol)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }.buttonStyle(.link)
        }
    }
}

struct CourseChatButton: View {
    @EnvironmentObject private var desk: Desk
    let item: Saved
    let step: Milestone

    var body: some View {
        let chat = try? CourseDiscussion(goal: item.id, step: step.id, in: desk.state)
        Button {
            desk.openCourseChat(item.id, step: step.id)
        } label: {
            Label(chat?.buttonTitle ?? "Course chat", systemImage: "bubble.left.and.text.bubble.right")
        }
        .reviewControl("course-chat-" + step.id.uuidString)
        .help("Keep the reading and follow-up questions for \(step.title) together.")
    }
}
