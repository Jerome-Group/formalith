import SwiftUI

struct NotePage: View {
    @EnvironmentObject var desk: Desk
    var item: Saved
    @Binding var note: Note
    @State private var editing = false
    @State private var active: UUID?
    @State private var showEvidence = false
    @StateObject private var cursor = EditorCursor()
    @AppStorage("note.font") var size = TextSize.note
    private var focusKey: String { desk.viewKey("section." + item.id.uuidString, goalID: desk.goal) }
    private var block: Block? { note.blocks.first(where: { $0.id == active }) ?? note.blocks.first }
    private var reviews: [ReviewStep] { desk.state.reviewSteps.filter { $0.note == item.id } }

    var body: some View {
        VStack(spacing: 0) {
            if let ref = desk.highlight, ref.record == item.id {
                SelectionTools(ref: ref).frame(height: 36)
            } else { toolbar }
            Divider()
            VSplitView {
                ScrollViewReader { scroll in
                    PaperScroll(maxWidth: 760) {
                        HStack {
                            Picker("Note type", selection: $note.type) { ForEach(Note.Kind.allCases, id: \.self) { Text($0.rawValue) } }
                                .labelsHidden().menuStyle(.borderlessButton).fixedSize()
                            if note.draft { Badge("Draft", .rust) }
                            if let origin = note.originGoal, desk.goal != origin { Badge("From \(desk.state.name(origin))", .lake) }
                            Spacer()
                        }
                        TextField("Title", text: desk.binding(item, \.title), axis: .vertical).textFieldStyle(.plain).serif(23)
                        if !reviews.isEmpty {
                            ForEach(reviews) { review in
                                VStack(alignment: .leading) {
                                    Button("Go to affected step") { active = review.block; editing = true }.buttonStyle(.link)
                                    ReviewExplanation(step: review)
                                }.tableSurface()
                            }
                        }
                        if let sketch = note.sketch {
                            SketchImage(sketch: sketch)
                            HStack {
                                Button("Edit drawing") { desk.editDrawing(item.id) }.disabled(item.record.archived)
                                Button("Attach to chat") {
                                    desk.attempt {
                                        try desk.flush()
                                        guard let saved = desk.state.current[item.id] else { return }
                                        desk.sketch = saved.ref
                                        desk.inspect = true
                                        desk.inspector = .chat
                                        desk.focusAgent()
                                    }
                                }
                            }.buttonStyle(.link)
                        }
                        if note.blocks.count == 1 && note.blocks.first?.text.trimmed.isEmpty == true {
                            if note.sketch == nil {
                                Empty("A blank page", "Write in the section editor below. Use $…$ for inline equations or create an equation block.")
                            } else if !editing {
                                Button("Add a caption", systemImage: "text.cursor") { editing = true }
                                    .buttonStyle(.link).disabled(item.record.archived)
                            }
                        } else {
                            MathPaper(sections: note.blocks.map(PaperSection.init),
                                      size: size, current: active, onPick: pick, onQuote: quote)
                        }
                        if let block {
                            let sources = note.sources.filter { ref in !note.blocks.contains { $0.citations.contains(ref) } }
                            let count = sources.count + block.citations.count + block.premises.count
                            DisclosureGroup(count == 0 ? "Add sources or premises" : "Sources and premises · \(count)", isExpanded: $showEvidence) {
                                evidence(block)
                                if !sources.isEmpty {
                                    SectionTitle("Source material")
                                    ForEach(sources, id: \.self) { ref in ReferenceButton(ref: ref) }
                                }
                            }
                            .disclosureGroupStyle(SourceDisclosureStyle())
                            .id("note-evidence")
                        }
                    }
                    .onChange(of: showEvidence) { _, expanded in
                        if expanded { scroll.scrollTo("note-evidence", anchor: .top) }
                    }
                }.frame(minHeight: 148)
                if editing, let block {
                    editor(block).frame(minHeight: 168, idealHeight: 255)
                }
            }
        }
        .onAppear {
            let saved = UserDefaults.standard.string(forKey: focusKey).flatMap(UUID.init(uuidString:))
            let target = desk.location.anchor.flatMap { $0.record == item.id ? $0.block : nil } ?? saved
            active = note.blocks.first { $0.id == target }?.id ?? note.blocks.first?.id
            editing = note.sketch == nil && note.blocks.first?.text.isEmpty == true
        }
        .onChange(of: desk.location.anchor) { _, ref in if ref?.record == item.id { active = ref?.block } }
        .onChange(of: active) { _, value in
            if desk.selected?.id == item.id { desk.activeBlock = value }
            UserDefaults.standard.set(value?.uuidString, forKey: focusKey)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 5) {
            Menu {
                ForEach(note.blocks) { block in
                    Button(block.role.rawValue + " · " + block.text.clipped(55)) { pick(block.id, false) }
                }
            } label: { MenuGlyph("Sections", "list.bullet") }.menuStyle(.borderlessButton).fixedSize().help("Sections")
            Glyph("Edit section", "pencil", active: editing) { editing.toggle() }
            Menu {
                ForEach(Block.Role.allCases, id: \.self) { role in Button(role.rawValue) { insert(role) } }
            } label: { Label("Add section", systemImage: "plus") }.fixedSize().menuStyle(.borderlessButton).help("Add section")
            Divider().frame(height: 16)
            Glyph(note.sketch == nil ? "Add a sketch" : "Edit drawing", "pencil.tip.crop.circle") {
                desk.editDrawing(item.id)
            }.disabled(item.record.archived)
            Glyph("Ask here", "bubble.left") { withReference { desk.askAbout($0) } }
            Glyph("Annotate section", "highlighter") { withReference { desk.panel = .annotation($0) } }
            Glyph("Link section", "link") { withReference { desk.panel = .connect($0) } }
            Glyph("Sources and premises", "arrow.triangle.branch", active: showEvidence) { showEvidence.toggle() }
            Spacer()
            Menu {
                Toggle("Retained draft", isOn: $note.draft)
                Button("Larger text") { size = min(size + 1, 28) }
                Button("Smaller text") { size = max(size - 1, 12) }
                Divider()
                Button("Save as reusable concept") { extract() }
                Menu("Develop this section in…") {
                    ForEach(desk.state.records(.goal)) { goal in
                        Button(MathLabel.plain(goal.title)) { extract(for: goal) }
                    }
                }
                Button("Formalize this statement in Lean…") {
                    withReference { ref in
                        desk.askAbout(ref, "Translate this statement faithfully into Lean. Spell out every hypothesis and the intended closed type. Create a Lean project and check the exact declaration. Explain any differences from the original.", mode: .formalize)
                    }
                }
                Button("Plan a computation…") {
                    withReference { ref in
                        desk.askAbout(ref, "Design a small exact experiment for this step. Create an editable project using Python or SageMath, explain the choice and show what the result can establish.", mode: .research)
                    }
                }
                Divider()
                Button("Build PDF handout", systemImage: "doc.richtext") { buildHandout() }
                    .disabled((note.sketch == nil && note.blocks.allSatisfy { $0.text.trimmed.isEmpty }) || desk.jobs.contains { $0.record == item.id })
                Button("Export…") { desk.panel = .export(item) }
            } label: { MenuGlyph("Note actions", "ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize()
        }.padding(.horizontal, 10).frame(height: 36).background(Color.margin.opacity(0.55))
    }

    private func evidence(_ block: Block) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Divider()
            HStack {
                Text("\(block.role.rawValue) · \(block.author)").subhead()
                Spacer()
                SourceMenu(sources: desk.state.records(.source)) { ref in
                    update(block.id) { if !$0.citations.contains(ref) { $0.citations.append(ref) } }
                }
                Button("Add premise…") {
                    desk.attempt { try desk.flush(); desk.panel = .premises(item.id, block.id) }
                }
            }
            ForEach(desk.state.active.filter { entry in
                let basis = entry.record.content.project?.basis
                return basis?.record == item.id && basis?.block == block.id
            }) { entry in
                HStack {
                    Button(MathLabel.plain(entry.title)) { desk.visit(.item(entry.id)) }.buttonStyle(.link)
                    if entry.record.content.project?.basis?.quote != block.text { Badge("Earlier statement", .rust) }
                    if let pair = desk.state.results(for: entry.id).first {
                        let state = pair.1.input?.revision == entry.revision ? pair.1.state.rawValue : "Inputs changed"
                        Button(state.capitalized) { desk.visit(.item(pair.0.id)) }
                    }
                }
            }
            ForEach(block.citations, id: \.self) { ref in
                HStack {
                    ReferenceButton(ref: ref)
                    Spacer()
                    Glyph("Remove citation", "minus.circle") { update(block.id) { $0.citations.removeAll { $0 == ref } } }
                }
            }
            ForEach(block.premises) { premise in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Label("Uses", systemImage: "arrow.triangle.branch").subhead()
                        ReferenceButton(ref: premise.current)
                        Spacer()
                        Glyph("Remove premise", "minus.circle") { update(block.id) { $0.premises.removeAll { $0.id == premise.id } } }
                    }
                    Text(premise.reason).font(.callout)
                    if let requirement = premise.requirement { MathPaper(requirement) }
                    if !premise.assessments.isEmpty {
                        DisclosureGroup("Assessment history") {
                            ReferenceButton(ref: premise.reference)
                            ForEach(Array(premise.assessments.enumerated()), id: \.offset) { _, assessment in
                                Text(assessment.unresolved == true ? "Open gap" : "Accepted with evidence").subhead()
                                MathPaper(assessment.evidence)
                                ReferenceButton(ref: assessment.reference)
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).tableSurface(9)
            }
        }
    }

    private func editor(_ block: Block) -> some View {
        let index = note.blocks.firstIndex(where: { $0.id == block.id }) ?? 0
        return VStack(spacing: 0) {
            HStack(spacing: 3) {
                Text("\(index + 1)").monospacedDigit().foregroundStyle(.secondary)
                Picker("Section kind", selection: Binding(get: { block.role }, set: { role in update(block.id) { $0.role = role } })) {
                    ForEach(Block.Role.allCases, id: \.self) { Text($0.rawValue) }
                }.labelsHidden().fixedSize()
                Glyph("Bold", "bold") { cursor.surround("**", "**") }
                Glyph("Italic", "italic") { cursor.surround("*", "*") }
                Glyph("Inline formula", "function") { cursor.surround("$", "$") }
                Glyph("Fraction", "divide") { cursor.surround("\\frac{", "}{}") }
                Spacer()
                Glyph("Suggest insertion", "text.badge.plus") {
                    cursor.assistance.request(item.id, desk: desk, cursor: cursor, block: block.id)
                }
                Glyph("Move up", "arrow.up") { note.blocks.swapAt(index, index - 1) }.disabled(index == 0)
                Glyph("Move down", "arrow.down") { note.blocks.swapAt(index, index + 1) }.disabled(index + 1 >= note.blocks.count)
                Glyph("Remove section", "trash") { remove(block) }.disabled(note.blocks.count == 1)
                Button("Done") { editing = false }
            }.padding(.horizontal, 10).frame(height: 37).background(Color.margin)
            EditorSurface(value: Binding(get: { note.blocks.first { $0.id == block.id }?.text ?? "" },
                                        set: { text in update(block.id) { $0.text = text; $0.author = "You" } }),
                          cursor: cursor, positionKey: block.id.uuidString, language: block.role == .equation ? "tex" : "md",
                          onSuggest: { cursor.assistance.suggestOrInsert(item.id, desk: desk, cursor: cursor, block: block.id) },
                          onRun: { insert(.paragraph) }, passageAction: {
                              desk.editorAction(item: item, block: block.id, intent: $0, selection: $1, line: $2, contents: $3)
                          })
                .id(block.id).background(Color(nsColor: .textBackgroundColor))
                .onAppear { DispatchQueue.main.async { cursor.text?.window?.makeFirstResponder(cursor.text) } }
                .onDisappear { cursor.assistance.dismiss() }
            InsertionBar(cursor)
        }
    }

    private func pick(_ id: UUID, _ edit: Bool) {
        desk.selectSection(id, in: item)
        active = id
        if edit { editing = true }
    }
    private func quote(_ id: UUID?, _ quote: String, _ action: PassageAction?) {
        guard !quote.isEmpty else { desk.highlight = nil; return }
        desk.selectPassage(item.reference(block: id, quote: quote), action: action)
    }
    private func buildHandout() {
        let id = item.id
        desk.perform("Prepare handout", record: id) { library in
            guard let source = desk.state.current[id] else { throw Problem.message("Reopen the note first.") }
            let record = try await Task.detached(priority: .userInitiated) {
                try library.develop(source, as: .manuscript)
            }.value
            try Task.checkCancellation()
            guard desk.library === library, !desk.quitting else { return }
            guard desk.state.current[id] == source else {
                throw Problem.message("The note changed. Build the handout again to use the updated version.")
            }
            let copy = try desk.add(record, navigate: desk.selected?.id == id)
            desk.session(copy.id).run(copy.id, desk: desk, openPreview: true)
        }
    }

    private func withReference(_ action: (Reference) -> Void) {
        guard let block else { return }
        desk.attempt {
            try desk.flush()
            guard let current = desk.state.current[item.id] else { return }
            let ref = current.reference(block: block.id, quote: block.text)
            desk.clip = ref
            action(ref)
        }
    }
    private func insert(_ role: Block.Role) {
        let created = Block(role: role)
        let position = note.blocks.firstIndex { $0.id == active }.map { $0 + 1 } ?? note.blocks.count
        note.blocks.insert(created, at: position)
        active = created.id
        editing = true
    }
    private func update(_ id: UUID, work: (inout Block) -> Void) {
        if let index = note.blocks.firstIndex(where: { $0.id == id }) { work(&note.blocks[index]) }
    }
    private func remove(_ block: Block) {
        guard note.blocks.count > 1 else { return }
        note.blocks.removeAll { $0.id == block.id }
        active = note.blocks.last?.id
    }
    private func extract(for goal: Saved) {
        withReference { ref in
            desk.attempt {
                let perspective = goal.record.content.goal
                var sections = [Block]()
                if let notation = perspective?.notation.nonempty {
                    sections.append(Block(role: .definition, text: notation, citations: [goal.ref], author: goal.author))
                }
                let premise = Premise(reference: ref, reason: "Compare this local interpretation with the original section when it changes.")
                sections.append(Block(role: .observation, text: ref.quote, citations: [ref], premises: [premise], author: block?.author ?? "You"))
                let value = Note(type: .argument, originGoal: goal.id, blocks: sections, sources: [ref], draft: true)
                let record = Record(title: "\(item.title) · \(goal.title)".clipped(120), content: .note(value),
                                    goals: [goal.id], subjects: goal.record.subjects)
                let copy = try desk.add(record, navigate: false)
                desk.visit(.item(copy.id), goal: goal.id)
            }
        }
    }

    private func extract() {
        guard let block else { return }
        withReference { ref in
            desk.attempt {
                var extracted = block
                extracted.id = UUID()
                let value = Note(type: .concept, originGoal: desk.goal, blocks: [extracted], sources: [ref], draft: note.draft)
                let title = block.text.trimmed.clipped(68).nonempty ?? "New concept"
                let concept = try desk.add(Record(title: title, content: .note(value), goals: item.record.goals, subjects: item.record.subjects))
                let link = Relation(from: concept.ref, to: ref, kind: .cites, reason: "Extracted from this section. The original stays in its study context.")
                try desk.add(Record(title: title, content: .relation(link), goals: item.record.goals), navigate: false)
            }
        }
    }
}

struct PremisePanel: View {
    @EnvironmentObject var desk: Desk
    let note: UUID
    let block: UUID
    @State private var target: UUID?
    @State private var section: UUID?
    @State private var reason = ""
    @State private var requirement = ""
    @State private var useClip = false
    private var targetRecord: Saved? { target.flatMap { desk.state.current[$0] } }
    private var blocks: [Block] { targetRecord?.record.content.note?.blocks.filter { target != note || $0.id != block } ?? [] }
    private var reference: Reference? {
        if useClip { return desk.clip }
        guard let record = targetRecord else { return nil }
        if record.kind == .note {
            guard let part = blocks.first(where: { $0.id == section }) else { return nil }
            return record.reference(block: part.id, quote: part.text)
        }
        return record.reference(quote: record.record.text.clipped(5000))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetTop("Which premise does this step use?")
            if desk.clip != nil { Toggle("Use the last selected passage", isOn: $useClip) }
            if !useClip {
                RecordPicker(label: "Record", entries: desk.state.active.filter { [.note, .result, .source, .exercise].contains($0.kind) }, selection: $target)
                if targetRecord?.kind == .note {
                    Picker("Section", selection: $section) {
                        Text("Choose a section").tag(UUID?.none)
                        ForEach(blocks) { entry in Text(entry.role.rawValue + " · " + entry.text.clipped(60)).tag(Optional(entry.id)) }
                    }
                }
            }
            if let ref = reference {
                Text(mathLabel: desk.state.caption(ref)).subhead()
                Text(ref.quote).lineLimit(6).textSelection(.enabled)
            }
            LabeledText("Why this premise is needed", $reason, "Which inference depends on it?", lines: 3)
            LabeledText("Evidence needed · optional", $requirement, "Which assumption must hold here?", lines: 2)
            HStack {
                Spacer()
                Button("Bind premise") {
                    guard let ref = reference, let item = desk.state.current[note] else { return }
                    desk.attempt {
                        try desk.flush()
                        let library = try desk.store()
                        let record = try library.read().bindingPremise(to: item, block: block, reference: ref,
                                                                       reason: reason, requirement: requirement)
                        desk.accept(try library.save(record, base: item.revision))
                        desk.panel = nil
                    }
                }.keyboardShortcut(.defaultAction).disabled(reference == nil || reason.trimmed.isEmpty || (reference?.record == note && reference?.block == block))
            }
        }.sheetSurface(565).onChange(of: target) { _, _ in section = blocks.first?.id }
    }
}
