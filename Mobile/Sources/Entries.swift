import SwiftUI
import UniformTypeIdentifiers

struct RecordRoute: View {
    @Environment(MobileWorkspace.self) private var workspace
    let id: UUID
    let reference: Reference?
    let edit: (RecordDraft) -> Void
    @State private var archived: Saved?
    @State private var detail = ""

    var body: some View {
        Group {
            if let reference {
                if let archived {
                    EntryDetail(saved: archived, anchor: archived.readingAnchor(reference),
                                isHistory: archived.revision != workspace.state.current[id]?.revision, edit: edit)
                } else if detail.isEmpty {
                    ProgressView("Opening passage")
                } else {
                    ContentUnavailableView("Passage unavailable", systemImage: "doc.questionmark", description: Text(detail))
                }
            } else if let versions = workspace.state.conflicts[id] {
                ConflictReview(versions: versions, previous: workspace.state.current[id], edit: edit)
            } else if let saved = workspace.state.current[id] {
                EntryDetail(saved: saved, anchor: nil, isHistory: false, edit: edit)
            } else {
                ContentUnavailableView("Record unavailable", systemImage: "doc.questionmark",
                                       description: Text("Merge the workspace copy containing this record."))
            }
        }
        .task(id: reference) {
            guard let reference else { return }
            archived = nil
            detail = ""
            do {
                let item = try await workspace.disk.exact(reference)
                guard item.contains(reference) else {
                    detail = "The cited location is missing from its saved version."
                    return
                }
                archived = item
            } catch { detail = error.localizedDescription }
        }
    }
}

struct ConflictReview: View {
    let versions: [Saved]
    let previous: Saved?
    let edit: (RecordDraft) -> Void

    var body: some View {
        Page {
            SectionTitle(versions.first?.title ?? "Conflicting changes")
            Subtitle("Changes overlap. Compare versions, then choose one as the starting point for a resolution. Every original version stays in history.")
            if let previous {
                NavigationLink(value: Destination.snapshot(previous)) {
                    Label("Read the last shared version", systemImage: "clock.arrow.circlepath")
                }.buttonStyle(.bordered)
            }
            ForEach(versions, id: \.revision) { version in
                Panel {
                    Text(version.title).font(.headline)
                    Subtitle(version.author + " · " + version.date.formatted(date: .abbreviated, time: .shortened))
                    Text(version.record.text.clipped(900)).font(.callout).textSelection(.enabled)
                    NavigationLink("Open version", value: Destination.snapshot(version))
                        .buttonStyle(.bordered)
                    Button("Resolve using this version") {
                        edit(RecordDraft(record: version.record, heads: versions.map(\.revision)))
                    }.buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle("Review versions")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct EntryDetail: View {
    @Environment(MobileWorkspace.self) private var workspace
    let saved: Saved
    let anchor: Reference?
    let isHistory: Bool
    let edit: (RecordDraft) -> Void
    @State private var versions: [Saved]?
    @State private var historyVisible = false
    @State private var annotation: PassageDraft?
    @State private var selection: MathSelection?
    @State private var citation: InlineLink?
    @State private var expanded = false

    private var focus: UUID? { expanded ? nil : anchor?.block }

    var body: some View {
        Group {
            if case .source(let source) = saved.record.content, source.isPDF, let digest = source.original {
                SourceReader(saved: saved, source: source, digest: digest, anchor: anchor)
            } else {
                Page {
                    entryHeader
                    if focus != nil {
                        Button("Show full " + saved.kind.label.lowercased(), systemImage: "rectangle.expand.vertical") {
                            expanded = true
                        }
                    }
                    entryBody
                    let links = workspace.state.links(for: saved.id)
                    if !links.isEmpty {
                        SectionTitle("Connections")
                        ForEach(links) { item in entryLink(item) }
                    }
                    if !saved.record.tags.isEmpty {
                        Subtitle(saved.record.tags.joined(separator: " · "))
                    }
                }
            }
        }
        .navigationTitle(saved.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    if !isHistory && workspace.state.conflicts[saved.id] == nil {
                        Button("Edit", systemImage: "pencil") { edit(RecordDraft(record: saved.record, base: saved.revision)) }
                    }
                    Button("Revision history", systemImage: "clock.arrow.circlepath") {
                        historyVisible = true
                        Task {
                            do { versions = try await workspace.disk.history(saved.id) }
                            catch { workspace.alert = error.localizedDescription }
                        }
                    }
                    if let selection {
                        Button("Annotate selected text", systemImage: "highlighter") {
                            annotation = PassageDraft(passage: saved.reference(block: selection.block, quote: selection.quote))
                        }
                    }
                    if case .note(let note) = saved.record.content {
                        Menu("Annotate a section", systemImage: "highlighter") {
                            ForEach(note.blocks.filter { $0.text.nonempty != nil }) { block in
                                Button(block.text.clipped(70)) {
                                    annotation = PassageDraft(passage: saved.reference(block: block.id, quote: block.text))
                                }
                            }
                        }
                    }
                } label: { Label("Record actions", systemImage: "ellipsis.circle") }
            }
        }
        .navigationDestination(item: $citation) { link in
            if let target = link.resolved {
                RecordRoute(id: target.record, reference: target, edit: edit)
            } else if link.targets.isEmpty {
                ContentUnavailableView("Citation unavailable", systemImage: "link",
                                       description: Text(link.label))
            } else {
                Page {
                    SectionTitle("Choose edition or passage")
                    ForEach(link.targets, id: \.self) { ref in
                        NavigationLink(value: Destination.record(ref.record, ref)) {
                            let title = workspace.state.current[ref.record]?.caption(for: ref)
                            Label(title ?? ref.sourceTitle ?? link.label, systemImage: "link")
                        }
                    }
                }
            }
        }
        .sheet(item: $annotation) { AnnotationEditor(draft: $0).environment(workspace) }
        .sheet(isPresented: $historyVisible) {
            NavigationStack {
                List {
                    if let versions {
                        ForEach(versions, id: \.revision) { version in
                            NavigationLink(value: version) {
                                VStack(alignment: .leading) {
                                    Text(version.date.formatted(date: .abbreviated, time: .shortened))
                                    Subtitle(version.author)
                                }
                            }
                        }
                    } else { ProgressView("Reading history") }
                }
                .navigationDestination(for: Saved.self) { version in
                    EntryDetail(saved: version, anchor: nil, isHistory: true, edit: { _ in })
                }
                .navigationTitle("Revision history")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { historyVisible = false } } }
            }
        }
    }

    private var entryHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(saved.kind.label, systemImage: saved.kind.glyph).font(.subheadline.weight(.medium)).foregroundStyle(Theme.accent)
            Text(saved.title).font(.system(.largeTitle, design: .serif)).accessibilityAddTraits(.isHeader)
            if isHistory { Subtitle("Saved version · " + saved.date.formatted(date: .abbreviated, time: .shortened)) }
        }
    }

    @ViewBuilder
    private var entryBody: some View {
        switch saved.record.content {
        case .note(let note):
            let blocks = note.blocks.filter { $0.text.nonempty != nil && (focus == nil || focus == $0.id) }
            if blocks.isEmpty { Subtitle("This note is empty. Use Edit to add a section.") }
            else {
                Panel {
                    let parts = blocks.map { MathPart($0).linking($0.inlineLinks, in: workspace.state) }
                    MathText(parts: parts, anchor: anchor?.block, open: { citation = $0 }) { selected in
                        if selection != selected { selection = selected }
                    }
                }
            }
            let sources = citedPassages(note.sources + blocks.flatMap(\.citations))
            if !sources.isEmpty {
                SectionTitle("Cited passages")
                Panel {
                    ForEach(Array(sources.enumerated()), id: \.offset) { _, source in ReferenceLink(reference: source) }
                }
            }
            let premises = blocks.flatMap(\.premises)
            if !premises.isEmpty {
                SectionTitle("Premises")
                Panel {
                    ForEach(premises) { premise in
                        ReferenceLink(reference: premise.current)
                        Subtitle(premise.reason)
                    }
                }
            }
        case .goal(let goal):
            GoalReader(saved: saved, goal: goal, focus: focus, edit: edit)
        case .source(let source):
            SourceMetadata(source: source)
            if let digest = source.original, !source.filename.isEmpty {
                ArtifactLink(name: source.filename, digest: digest)
            }
        case .project(let project):
            ProjectReader(saved: saved, project: project, anchor: anchor)
        case .result(let run):
            ResultReader(result: run)
        case .conversation(let chat):
            ConversationReader(chat: chat, focus: focus, open: { citation = $0 })
        case .subject(let subject):
            if let code = subject.code.nonempty { Subtitle("MSC " + code) }
            if subject.overview.nonempty != nil { Panel { MathText(subject.overview) } }
            ForEach(workspace.state.active.filter { $0.record.subjects.contains(saved.id) }) { item in entryLink(item) }
        case .annotation(let mark):
            Panel {
                ReferenceLink(reference: mark.passage)
                if let snapshot = mark.passage.region?.snapshot { RegionImage(digest: snapshot) }
                if let quote = mark.passage.quote.nonempty { Text(quote).font(.body.italic()).textSelection(.enabled) }
                if let idea = mark.idea.nonempty { MathText(idea) }
                if let question = mark.question.nonempty { SectionTitle("Question"); MathText(question) }
                if let answer = mark.answer.nonempty { SectionTitle("Saved answer"); MathText(answer) }
                if mark.settled == true { Label("Settled", systemImage: "checkmark.circle") }
                if let reply = mark.reply { ReferenceLink(reference: reply) }
                if let conversation = mark.conversation {
                    NavigationLink("Open conversation", value: Destination.record(conversation))
                }
            }
        case .relation(let relation):
            Panel {
                SectionTitle(relation.kind.rawValue)
                if relation.tentative { Subtitle("Tentative connection") }
                MathText(relation.reason)
                ReferenceLink(reference: relation.from)
                ReferenceLink(reference: relation.to)
            }
        case .exercise(let exercise):
            Panel {
                MathText(exercise.prompt)
                if let source = exercise.source { ReferenceLink(reference: source) }
                if let draft = exercise.draft, draft.work.nonempty != nil {
                    SectionTitle("Draft")
                    MathText(draft.work)
                }
            }
            if !exercise.hints.isEmpty {
                DisclosureGroup("Hints") {
                    ForEach(Array(exercise.hints.enumerated()), id: \.offset) { _, hint in MathText(hint) }
                }
            }
            if exercise.solution.nonempty != nil { DisclosureGroup("Solution") { MathText(exercise.solution) } }
            ForEach(exercise.attempts.filter { focus == nil || focus == $0.id }) { attempt in
                Panel {
                    Subtitle(attempt.date.formatted(date: .abbreviated, time: .shortened))
                    Subtitle((attempt.support ?? .unspecified).label)
                    if let question = attempt.question, question != exercise.prompt { MathText(question) }
                    MathText(attempt.work)
                    if let source = attempt.source, source != exercise.source { ReferenceLink(reference: source) }
                    if attempt.feedback.nonempty != nil { MathText(attempt.feedback) }
                }
            }
        case .proposal(let proposal):
            Panel {
                Subtitle(proposal.state.rawValue.capitalized)
                MathText(proposal.explanation)
                if proposal.change.nonempty != nil { Text(proposal.change).font(.body.monospaced()).textSelection(.enabled) }
                if let target = proposal.target { ReferenceLink(reference: target) }
            }
        }
    }

    private func citedPassages(_ values: [Reference]) -> [Reference] {
        var seen = Set<Reference>()
        return values.filter { seen.insert($0).inserted }
    }

    private func entryLink(_ item: Saved) -> some View {
        NavigationLink(value: Destination.record(item.id)) { EntryRow(saved: item) }
            .buttonStyle(.plain)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct RegionImage: View {
    @Environment(MobileWorkspace.self) private var workspace
    let digest: String
    @State private var image: UIImage?
    @State private var unavailable = false

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .accessibilityLabel("Saved PDF region")
            } else if unavailable {
                Subtitle("The saved region image is unavailable in this copy.")
            } else {
                ProgressView("Opening saved region")
            }
        }
        .task(id: digest) {
            let bytes = try? await workspace.disk.data(digest)
            image = bytes.flatMap(UIImage.init(data:))
            unavailable = image == nil
        }
    }
}

struct ReferenceLink: View {
    @Environment(MobileWorkspace.self) private var workspace
    let reference: Reference

    var body: some View {
        let state = workspace.state
        let location = state.readingLocation(reference) ?? reference
        let route = state.current[reference.record]?.record.content.source?.link(for: reference)
        NavigationLink(value: Destination.record(reference.record, location)) {
            VStack(alignment: .leading, spacing: 4) {
                Label(state.current[reference.record]?.title ?? "Saved passage", systemImage: "link")
                if location.locator.nonempty != nil { Subtitle(location.locator) }
                if let route {
                    if let page = route.currentPage {
                        Subtitle((route.matched ? "Matched" : "Linked") + " to page \(page) in the new edition")
                    } else if route.route == .choose {
                        Subtitle("Original shown. Compare editions on Mac.")
                    }
                }
            }
        }
        if location.revision != reference.revision {
            NavigationLink(value: Destination.record(reference.record, reference)) {
                Label("Cited copy · \(reference.locator)", systemImage: "clock.arrow.circlepath").font(.footnote)
            }
        }
    }
}

struct GoalReader: View {
    @Environment(MobileWorkspace.self) private var workspace
    let saved: Saved
    let goal: Goal
    let focus: UUID?
    let edit: (RecordDraft) -> Void

    var body: some View {
        Subtitle([goal.kind.rawValue, goal.grouping.nonempty].compactMap { $0 }.joined(separator: " · "))
        if goal.objective.nonempty != nil { Panel { MathText(goal.objective) } }
        if let syllabus = goal.syllabus {
            Panel {
                SectionTitle("Syllabus")
                if let purpose = goal.syllabusUse?.nonempty { MathText(purpose) }
                ReferenceLink(reference: syllabus)
            }
        }
        if !goal.path.isEmpty || goal.guidance.nonempty != nil {
            SectionTitle("Learning path")
            Panel {
                if let guidance = goal.guidance.nonempty { MathText(guidance) }
                ForEach(goal.path.filter { focus == nil || focus == $0.id }) { milestone in
                    LabeledContent(milestone.title, value: milestone.stage.rawValue)
                    if let reason = milestone.reason.nonempty { Subtitle(reason) }
                    if let source = milestone.source { ReferenceLink(reference: source) }
                    if let readings = milestone.companions, !readings.isEmpty {
                        Subtitle("Read alongside")
                        ForEach(readings, id: \.self) { ReferenceLink(reference: $0) }
                    }
                    if milestone.id != goal.path.last?.id { Divider() }
                }
            }
        }
        let fields = [("Progress", goal.progress), ("Notation", goal.notation), ("Decisions", goal.decisions), ("Open questions", goal.questions)]
        ForEach(fields.filter { $0.1.nonempty != nil }, id: \.0) { title, text in
            Panel { SectionTitle(title); MathText(text) }
        }
        if let source = goal.primarySource, let item = workspace.state.current[source] {
            SectionTitle("Main reference")
            NavigationLink(value: Destination.record(source)) { EntryRow(saved: item) }.buttonStyle(.plain)
        }
        let items = workspace.state.active.filter { item in
            if case .goal(let nested) = item.record.content { return nested.parent == saved.id }
            return item.record.goals.contains(saved.id)
        }
        if !items.isEmpty {
            SectionTitle("Linked work")
            ForEach(items) { item in
                NavigationLink(value: Destination.record(item.id)) { EntryRow(saved: item) }.buttonStyle(.plain)
            }
        }
        if saved.revision == workspace.state.current[saved.id]?.revision {
            Button("Add a note to this goal", systemImage: "note.text.badge.plus") {
                if let note = try? Record.make(kind: .note, title: "", goal: saved.id) { edit(RecordDraft(record: note)) }
            }.buttonStyle(.bordered)
        }
    }
}

struct ConversationReader: View {
    @Environment(MobileWorkspace.self) private var workspace
    let chat: Dialogue
    let focus: UUID?
    let open: (InlineLink) -> Void

    var body: some View {
        Subtitle("Saved conversation · " + chat.mode.rawValue)
        if let origin = chat.origin {
            Subtitle("Exploring from")
            ReferenceLink(reference: origin)
        }
        if chat.turns.isEmpty {
            Subtitle("Add a question using Edit, or merge a workspace copy from your desktop.")
        }
        ForEach(chat.turns.filter { focus == nil || focus == $0.id }) { turn in
            Panel {
                Subtitle(turn.date.formatted(date: .abbreviated, time: .shortened) + " · " + turn.mode.rawValue)
                MathText(turn.question)
                if let answer = turn.answer.nonempty {
                    Divider()
                    let part = MathPart(answer).linking(turn.inlineLinks, in: workspace.state)
                    MathText(parts: [part], open: open)
                } else {
                    Subtitle(turn.provider.isEmpty ? "Saved question" : turn.status.rawValue.capitalized)
                }
                if let passage = turn.passage { ReferenceLink(reference: passage) }
                ForEach(Array((turn.companions ?? []).enumerated()), id: \.offset) { _, ref in ReferenceLink(reference: ref) }
                if !turn.context.isEmpty {
                    DisclosureGroup("Saved context") {
                        ForEach(Array(turn.context.enumerated()), id: \.offset) { _, ref in ReferenceLink(reference: ref) }
                    }
                }
            }
        }
    }
}

struct ResultReader: View {
    let result: ResultRecord

    var body: some View {
        Panel {
            Text(result.action).font(.headline)
            Subtitle(result.state.rawValue.capitalized + " · " + result.finished.formatted(date: .abbreviated, time: .shortened))
            Subtitle(result.source)
            if let input = result.input { ReferenceLink(reference: input) }
            if let environment = result.environment.nonempty { LabeledContent("Environment", value: environment) }
        }
        if result.output.nonempty != nil { Panel { SectionTitle("Output"); resultText(result.output) } }
        if result.diagnostics.nonempty != nil { Panel { SectionTitle("Diagnostics"); resultText(result.diagnostics) } }
        if !result.files.isEmpty {
            Panel {
                SectionTitle("Artifacts")
                ForEach(result.files.keys.sorted(), id: \.self) { name in
                    if let digest = result.files[name] { ArtifactLink(name: name, digest: digest) }
                }
            }
        }
    }

    private func resultText(_ text: String) -> some View {
        Text(text).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
    }
}

struct SourceMetadata: View {
    let source: Source

    var body: some View {
        Panel {
            SectionTitle("Source details")
            LabeledContent("Type", value: source.type.rawValue)
            LabeledContent("Access", value: source.access)
            ForEach([("Authors", source.authors), ("Year", source.year), ("Publisher", source.publisher),
                     ("Edition", source.edition), ("DOI", source.doi), ("Licence", source.licence),
                     ("Provenance", source.provenance)].filter { $0.1.nonempty != nil }, id: \.0) { label, value in
                LabeledContent(label, value: value).textSelection(.enabled)
            }
            if let url = URL(string: source.url), ["https", "http"].contains(url.scheme ?? "") {
                Link("Publication link", destination: url)
            }
            if source.abstract.nonempty != nil { Divider(); MathText(source.abstract) }
        }
    }
}
