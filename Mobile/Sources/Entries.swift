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
            if let archived, archived.id == reference.record, archived.revision == reference.revision,
               archived.contains(reference) { return }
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
                    Text(mathLabel: version.title).font(.headline)
                    Subtitle(version.author + " · " + version.date.formatted(date: .abbreviated, time: .shortened))
                    Text(version.record.text.clipped(900)).font(.callout).textSelection(.enabled)
                    NavigationLink("Open version", value: Destination.snapshot(version))
                        .buttonStyle(.bordered)
                    Button("Resolve using this version") {
                        edit(RecordDraft(record: version.record, heads: versions.map(\.revision)))
                    }.primaryActionStyle()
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
    @Environment(ReadingPath.self) private var path
    @State private var annotation: PassageDraft?
    @State private var selection: MathSelection?
    @State private var outline = ReadingOutline()
    @State private var expanded = false
    @State private var showingFiles = false
    @Environment(\.horizontalSizeClass) private var width

    private var focus: UUID? { expanded ? nil : anchor?.block }

    var body: some View {
        let build = workspace.state.readingPDF(for: saved, at: anchor)
        Group {
            if let build, !showingFiles {
                SourceReader(saved: saved, digest: build, anchor: anchor,
                             showFiles: saved.kind == .source ? nil : { showingFiles = true })
                    .id(build)
            } else if let sketch = saved.record.content.note?.sketch {
                SketchNote(item: saved, sketch: sketch, history: isHistory) { selection = $0 }
            } else if saved.kind == .note || saved.kind == .conversation {
                StudyReader(outline: outline, saved: saved, anchor: anchor, isHistory: isHistory,
                            open: { path.follow($0, in: workspace.state) }) { selection = $0 }
                    .id(saved.revision)
            } else {
                Page(maxWidth: saved.kind == .exercise ? 710 : 940) {
                    entryHeader
                    if build != nil {
                        Button("Read PDF", systemImage: "doc.richtext") { showingFiles = false }
                            .primaryActionStyle()
                    }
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
        .safeAreaInset(edge: .top) {
            if !isHistory && saved.keptBothVersions {
                NavigationLink(value: Destination.history(saved.id)) {
                    Label("Both edits saved · Compare versions", systemImage: "arrow.triangle.branch")
                        .font(.subheadline).padding(10).frame(maxWidth: .infinity).background(Theme.paper)
                }
            }
        }
        .onAppear { if !isHistory { workspace.opened(saved) } }
        .navigationTitle(saved.kind == .note || saved.kind == .conversation ? saved.kind.label : MathLabel.plain(saved.title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            JumpButton(title: width == .compact ? "Go to" : workspace.folder?.name ?? saved.kind.label)
            if width != .compact, saved.kind == .conversation || saved.kind == .note {
                ToolbarItem(placement: .topBarTrailing) { ask }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    if width == .compact, saved.kind == .conversation || saved.kind == .note { ask }
                    if saved.kind == .exercise || saved.record.content.source?.isReadingText == true || (width == .compact && (saved.kind == .note || saved.kind == .conversation)) {
                        Section("Reading size") { ReadingSizeControls() }
                    }
                    if !isHistory && workspace.state.conflicts[saved.id] == nil {
                        if saved.kind == .note {
                            Button("Draw in note", systemImage: "pencil.tip.crop.circle") { workspace.editDrawing(saved) }
                        }
                        Button("Edit", systemImage: "pencil") { edit(RecordDraft(record: saved.record, base: saved.revision)) }
                    }
                    if !isHistory {
                        NavigationLink(value: Destination.map(anchor ?? saved.ref, saved.record.goals.first)) {
                            Label("Show map", systemImage: "point.3.connected.trianglepath.dotted")
                        }
                    }
                    NavigationLink(value: Destination.history(saved.id)) {
                        Label("Revision history", systemImage: "clock.arrow.circlepath")
                    }
                    if let selection {
                        Button("Annotate selected text", systemImage: "highlighter") {
                            annotation = PassageDraft(passage: passage(selection))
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
        .safeAreaInset(edge: .bottom) {
            if !isHistory && saved.kind == .conversation && selection == nil {
                Button {
                    path.newConversation = RecordDraft(record: saved.record, base: saved.revision)
                } label: {
                    HStack {
                        Image(systemName: "bubble.left.and.text.bubble.right")
                        Text(saved.record.content.conversation?.turns.last?.isSavedQuestion == true ? "Open saved question" : "Reply in chat")
                        Spacer()
                        if let model = workspace.link.model, workspace.fromMac {
                            Text(model.id).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Image(systemName: "arrow.up.circle.fill").font(.title2)
                    }.font(.subheadline.weight(.medium))
                        .padding(.horizontal, 16).frame(maxWidth: 740, minHeight: 52)
                }.frame(maxWidth: .infinity).background(.regularMaterial)
            } else if let selection {
                HStack(spacing: 25) {
                    ask
                    Button("Annotate", systemImage: "highlighter") {
                        annotation = PassageDraft(passage: passage(selection))
                    }
                }
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 46).background(.regularMaterial)
            }
        }
        .sheet(item: $annotation) { AnnotationEditor(draft: $0).environment(workspace) }
    }

    private func passage(_ selection: MathSelection) -> Reference {
        if saved.record.content.source?.isReadingText == true {
            return saved.reference(page: 1, quote: selection.quote)
        }
        return saved.reference(block: selection.block, quote: selection.quote)
    }

    private var ask: some View {
        Button("Ask about this", systemImage: "bubble.left") {
            if let selection { path.excerpt = ReadingExcerpt(saved, text: selection.quote, origin: passage(selection)) }
            else {
                Task {
                    let text = saved.record.content.note?.sketch == nil ? await outline.excerpt() : (saved.record.text.nonempty ?? saved.title)
                    path.excerpt = ReadingExcerpt(saved, text: text)
                }
            }
        }
    }

    private var entryHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            let label = saved.record.content.goal.map { [$0.kind.rawValue, $0.grouping.nonempty].compactMap { $0 }.joined(separator: " · ") }
            Label(label ?? saved.kind.label, systemImage: saved.kind.glyph).font(.subheadline.weight(.medium)).foregroundStyle(Theme.accent)
            Text(mathLabel: saved.title).font(.system(.title2, design: .serif)).accessibilityAddTraits(.isHeader)
            if !isHistory, let group = workspace.usage?.group(saved.id) {
                CostDisclosure(value: group.totals)
            }
            if isHistory { Subtitle("Saved version · " + saved.date.formatted(date: .abbreviated, time: .shortened)) }
        }
    }

    @ViewBuilder
    private var entryBody: some View {
        switch saved.record.content {
        case .note, .conversation: EmptyView()
        case .goal(let goal):
            GoalReader(saved: saved, goal: goal, focus: focus, edit: edit)
        case .source(let source):
            if source.isReadingText, let digest = source.original {
                TextReading(id: saved.id, digest: digest, selection: $selection)
                    .id(saved.revision)
            }
            SourceMetadata(source: source)
            if let digest = source.original, !source.filename.isEmpty {
                ArtifactLink(name: source.filename, digest: digest)
            }
        case .project(let project):
            if !isHistory, workspace.services?.calculations == true {
                RunOnMac(item: saved, language: project.language)
            }
            ProjectReader(saved: saved, project: project, anchor: anchor)
        case .result(let run):
            ResultReader(result: run)
        case .subject(let subject):
            if let code = subject.code.nonempty { Subtitle("MSC " + code) }
            if subject.overview.nonempty != nil { Panel { MathText(subject.overview) } }
            if !isHistory {
                ViewThatFits(in: .horizontal) {
                    HStack { subjectActions }
                    VStack(alignment: .leading) { subjectActions }
                }
            }
            let children = workspace.overview.subjects.filter { $0.subject.record.content.subject?.parent == saved.id }
            if !children.isEmpty {
                SectionTitle("Subfields")
                ForEach(children) { child in entryLink(child.subject) }
            }
            if let shelf = workspace.overview.subjects.first(where: { $0.id == saved.id }) {
                if shelf.items.isEmpty && children.isEmpty { Subtitle("File goals, notes and sources here to see them together.") }
                ForEach(shelf.contents, id: \.kind) { category in
                    SectionTitle(category.kind.rawValue)
                    ForEach(category.rows) { item in entryLink(item) }
                }
            }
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
            Practice(saved: saved, exercise: exercise, focus: focus,
                     current: !isHistory && anchor == nil && workspace.state.conflicts[saved.id] == nil)
        case .proposal(let proposal):
            Panel {
                Subtitle(proposal.state.rawValue.capitalized)
                if let explanation = proposal.reviewExplanation { MathText(explanation) }
                if let premise = proposal.proposedPremise {
                    SectionTitle("Required premise")
                    ReferenceLink(reference: premise.reference)
                    if let requirement = premise.requirement { MathText(requirement) }
                } else if let note = (try? proposal.proposedRecord())?.content.note {
                    MathText(parts: note.blocks.map { MathPart($0).linking($0.inlineLinks, in: workspace.state) },
                             open: { path.follow($0, in: workspace.state) })
                    if note.reviewSources.count == 1, let ref = note.reviewSources.first {
                        ReferenceLink(reference: ref)
                    } else if !note.reviewSources.isEmpty {
                        DisclosureGroup("Sources") {
                            ForEach(note.reviewSources, id: \.self) { ReferenceLink(reference: $0) }
                        }.disclosureGroupStyle(SourceDisclosureStyle())
                    }
                } else if proposal.change.nonempty != nil {
                    Text(proposal.change).font(.body.monospaced()).textSelection(.enabled)
                }
                if let target = proposal.target { ReferenceLink(reference: target) }
            }
        }
    }

    @ViewBuilder private var subjectActions: some View {
        Button("New goal", systemImage: "scope") {
            let goal = Record(title: "", content: .goal(Goal()), subjects: [saved.id])
            edit(RecordDraft(record: goal))
        }.primaryActionStyle()
        Button("Add subfield", systemImage: "folder.badge.plus") {
            let subject = Record(title: "", content: .subject(Subject(parent: saved.id)))
            edit(RecordDraft(record: subject))
        }.buttonStyle(.bordered)
    }

    private func entryLink(_ item: Saved) -> some View {
        NavigationLink(value: Destination.record(item.id)) { EntryRow(saved: item) }
            .buttonStyle(.plain)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct TextReading: View {
    @Environment(MobileWorkspace.self) private var workspace
    let id: UUID
    let digest: String
    @Binding var selection: MathSelection?
    @State private var text: String?
    @State private var failed = false

    var body: some View {
        Group {
            if let text {
                MathText(parts: [MathPart(text, id: id)], select: { selection = $0 })
            } else if failed {
                Subtitle("Couldn’t read the text here. Open the original file below.")
            } else {
                ProgressView("Opening text")
            }
        }
        .task(id: digest) {
            let data = try? await workspace.disk.data(digest)
            guard !Task.isCancelled else { return }
            text = data.flatMap(Catalog.decodeText)
            failed = text == nil
        }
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
    @Environment(ReadingPath.self) private var path
    @Environment(MobileWorkspace.self) private var workspace
    let reference: Reference
    var compact = false

    var body: some View {
        let state = workspace.state
        let location = state.readingLocation(reference) ?? reference
        let current = state.current[reference.record]
        let route = current?.record.content.source?.link(for: reference)
        let name = current?.revision == location.revision ? current?.title : location.sourceTitle
        let title = name ?? "Saved passage"
        let short = [StudyLabel.make(title), location.locator.nonempty].compactMap { $0 }.joined(separator: " · ")
        Button { path.follow(location) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Label {
                    Text(mathLabel: compact ? short : title).multilineTextAlignment(.leading)
                } icon: { Image(systemName: compact ? "book" : "link") }
                .font(compact ? .subheadline.weight(.medium) : .body)
                .foregroundStyle(Theme.accent)
                if !compact && location.locator.nonempty != nil { Subtitle(location.locator) }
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
            Button { path.follow(reference) } label: {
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
        let guide = saved.revision == workspace.state.current[saved.id]?.revision ? workspace.overview.courses[saved.id] : nil
        let steps = goal.path.filter { focus == nil || focus == $0.id }
        let practice = ReadingExercises(workspace.state, goal: saved.id)
        let exercises = Set(steps.flatMap { practice.at($0.source).map(\.id) })
        let common = commonReading
        let introduction = goal.sharedReason
        let allNext = steps.count > 1 && steps.allSatisfy { $0.stage == .next }
        if goal.objective.nonempty != nil { Panel { MathText(goal.objective) } }
        if let syllabus = goal.syllabus {
            Panel {
                SectionTitle("Syllabus")
                if let purpose = goal.syllabusUse?.nonempty { MathText(purpose) }
                ReferenceLink(reference: syllabus)
            }
        }
        if let guide {
            SectionTitle(focus == nil ? "Course outline" : "Course step")
            if focus == nil { Subtitle(guide.summary) }
            MobileCourseRows(item: saved, guide: guide, focus: focus)
            if let guidance = goal.guidance.nonempty, focus == nil {
                DisclosureGroup("How to study this course") { MathText(guidance) }
            }
        } else if !goal.path.isEmpty || goal.guidance.nonempty != nil {
            HStack {
                SectionTitle("Learning path")
                Spacer()
                if allNext { Subtitle("\(steps.count) up next") }
            }
            Panel {
                if let guidance = goal.guidance.nonempty { MathText(guidance) }
                if let common { ReferenceLink(reference: common.ref) }
                if let introduction { Subtitle(introduction) }
                ForEach(Array(steps.enumerated()), id: \.element.id) { index, milestone in
                    if index != 0 || common != nil || introduction != nil { Divider() }
                    LearningStepRow(step: milestone, number: steps.count > 1 ? index + 1 : nil,
                                    showsStage: !allNext, showsReason: introduction == nil,
                                    sharedBook: common != nil, exercises: practice.at(milestone.source))
                    if goal.kind == .course, workspace.state.current[saved.id]?.revision == saved.revision {
                        CourseChatLink(item: saved, step: milestone)
                            .buttonStyle(ActionStyle()).font(.subheadline.weight(.medium))
                    }
                    if let readings = milestone.companions, !readings.isEmpty {
                        Subtitle("Read alongside")
                        ForEach(readings, id: \.self) { ReferenceLink(reference: $0) }
                    }
                }
            }
        }
        let fields = [("Progress", goal.progress), ("Notation", goal.notation), ("Decisions", goal.decisions), ("Open questions", goal.questions)]
        ForEach(fields.filter { $0.1.nonempty != nil }, id: \.0) { title, text in
            Panel { SectionTitle(title); MathText(text) }
        }
        if let source = goal.primarySource, source != common?.id, guide?.represented.contains(source) != true, let item = workspace.state.current[source] {
            SectionTitle("Main reference")
            NavigationLink(value: Destination.record(source)) { EntryRow(saved: item) }.buttonStyle(.plain)
        }
        let items = workspace.state.active.filter { item in
            if let guide, focus != nil || guide.represented.contains(item.id) || item.id == goal.syllabus?.record { return false }
            if case .goal(let nested) = item.record.content { return nested.parent == saved.id }
            return item.record.goals.contains(saved.id) && !exercises.contains(item.id) &&
                item.id != common?.id && item.id != goal.primarySource
        }
        if !items.isEmpty {
            SectionTitle("Linked work")
            ForEach(workspace.state.readingList(items)) { item in
                NavigationLink(value: Destination.record(item.id)) { EntryRow(saved: item) }.buttonStyle(.plain)
            }
        }
        if saved.revision == workspace.state.current[saved.id]?.revision {
            Button("Add a note to this goal", systemImage: "note.text.badge.plus") {
                if let note = try? Record.make(kind: .note, title: "", goal: saved.id) { edit(RecordDraft(record: note)) }
            }.buttonStyle(.bordered)
        }
    }

    private var commonReading: Saved? {
        guard let ref = goal.sharedReading, let paper = workspace.state.current[ref.record],
              paper.kind == .source, paper.revision == ref.revision,
              workspace.state.conflicts[paper.id] == nil, workspace.state.waiting[paper.id] == nil else { return nil }
        return paper
    }
}

struct MobileCourseRows: View {
    @Environment(MobileWorkspace.self) private var workspace
    @Environment(ReadingPath.self) private var path
    let item: Saved
    let guide: CourseGuide
    var focus: UUID?

    var body: some View {
        CourseRows(guide: guide, state: workspace.state, focus: focus, open: { path.follow($0) }, study: { step, entry in
            do {
                let chat = try CourseDiscussion(goal: item.id, step: step.id, in: workspace.state)
                path.newConversation = RecordDraft(record: chat.record, base: chat.existing?.revision, assignment: entry)
            } catch { workspace.alert = error.localizedDescription }
        }) { step in
            CourseChatLink(item: item, step: step).buttonStyle(ActionStyle())
        } reading: { ref in
            ReferenceLink(reference: ref, compact: true).frame(minHeight: 44)
        } work: { entry in
            NavigationLink(value: Destination.record(entry.id)) {
                Label(MathLabel.plain(entry.title), systemImage: entry.kind.glyph)
                    .font(.subheadline).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct LearningStepRow: View {
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var size
    let step: Milestone
    let number: Int?
    let showsStage: Bool
    let showsReason: Bool
    let sharedBook: Bool
    let exercises: [Saved]

    private var columns: AnyLayout {
        width == .regular && !size.isAccessibilitySize
            ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 24))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            if let number {
                Text(String(format: "%02d", number))
                    .font(.footnote.monospacedDigit()).foregroundStyle(Theme.secondary)
            }
            columns {
                VStack(alignment: .leading, spacing: 4) {
                    if sharedBook, let source = step.source {
                        NavigationLink(value: Destination.record(source.record, source)) {
                            Text(mathLabel: step.title).multilineTextAlignment(.leading)
                                .fontWeight(.medium)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .accessibilityHint("Open reading · " + source.locator)
                    } else {
                        Text(mathLabel: step.title).fontWeight(.medium)
                    }
                    if showsReason, let reason = step.reason.nonempty { Subtitle(reason) }
                    if !sharedBook, let source = step.source { ReferenceLink(reference: source) }
                    if showsStage { Subtitle(step.stage.rawValue) }
                }
                if !exercises.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(exercises) { exercise in
                            NavigationLink(value: Destination.record(exercise.id)) {
                                Label(MathLabel.plain(exercise.title), systemImage: "checklist")
                                    .font(.subheadline).multilineTextAlignment(.leading)
                                    .foregroundStyle(Theme.accent)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("Practice · " + exercise.title)
                        }
                    }
                }
            }
        }
    }
}

struct ResultReader: View {
    @Environment(MobileWorkspace.self) private var workspace
    let result: ResultRecord
    @State private var basis: Reference?
    @State private var equation: String?

    private var symbol: String {
        switch result.state {
        case .completed: "checkmark.circle"
        case .incomplete, .failed: "exclamationmark.triangle"
        case .cancelled: "stop.circle"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(result.action + " · " + result.state.rawValue.capitalized, systemImage: symbol)
                .font(.headline)
                .foregroundStyle(result.state == .completed ? Theme.accent : Theme.ink)
            Subtitle(result.finished.formatted(date: .abbreviated, time: .shortened))
            if let input = result.input {
                NavigationLink(value: Destination.record(input.record, input)) {
                    Label("Open " + (input.file ?? "saved input"), systemImage: "doc.text")
                }
                if workspace.state.current[input.record]?.revision != input.revision {
                    Subtitle("This result used an earlier version of the project.")
                }
            }
            if let basis {
                SectionTitle("Informal claim")
                ReferenceLink(reference: basis)
            }
        }
        .task(id: result.files["work.tex"] ?? result.files["value.tex"]) {
            equation = nil
            if let key = result.files["work.tex"] ?? result.files["value.tex"], let data = try? await workspace.disk.data(key), !Task.isCancelled {
                equation = String(decoding: data, as: UTF8.self)
            }
        }
        .task(id: result.input) {
            basis = nil
            guard result.action == "Lean check", let input = result.input else { return }
            basis = try? await workspace.disk.exact(input).record.content.project?.basis
        }
        if let comparison = result.comparison {
            Panel {
                Label(comparison.matched ? "Matches prediction" : "Differs from prediction",
                      systemImage: comparison.matched ? "equal.circle" : "notequal")
                Text(comparison.condition)
                Subtitle(comparison.observed)
            }
        }
        if result.output.nonempty != nil {
            Panel {
                SectionTitle(result.action == "Lean check" ? "Observed check" : "Output")
                if let equation { MathText("$$\n" + equation + "\n$$") }
                else { resultText(result.readerOutput) }
            }
        }
        if result.diagnostics.nonempty != nil { Panel { SectionTitle("Diagnostics"); resultText(result.diagnostics) } }
        if !result.files.isEmpty {
            Panel {
                SectionTitle("Artifacts")
                ForEach(result.files.keys.sorted(), id: \.self) { name in
                    if let digest = result.files[name] { ArtifactLink(name: name, digest: digest) }
                }
            }
        }
        if result.source.nonempty != nil {
            DisclosureGroup("Source used") {
                SourceListing(text: result.source)
            }.disclosureGroupStyle(SourceDisclosureStyle())
        }
        if result.environment.nonempty != nil || result.readerOutput != result.output {
            DisclosureGroup("Run details") {
                if result.environment.nonempty != nil { resultText(result.environment) }
                if result.readerOutput != result.output {
                    SectionTitle("Original output")
                    resultText(result.output)
                }
            }
        }
    }

    private func resultText(_ text: String) -> some View {
        Text(verbatim: text).font(.system(.callout, design: .monospaced))
            .textSelection(.enabled).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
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

struct CourseChatLink: View {
    @Environment(MobileWorkspace.self) private var workspace
    @Environment(ReadingPath.self) private var path
    let item: Saved
    let step: Milestone

    var body: some View {
        if let discussion = try? CourseDiscussion(goal: item.id, step: step.id, in: workspace.state) {
            if let chat = discussion.existing, chat.record.content.conversation?.turns.isEmpty == false {
                NavigationLink(value: Destination.record(chat.id)) {
                    Text(discussion.buttonTitle)
                }.accessibilityHint("Open the discussion for " + step.title)
            } else {
                Button(discussion.buttonTitle) {
                    path.newConversation = RecordDraft(record: discussion.record, base: discussion.existing?.revision,
                                                       prefill: discussion.opening)
                }.accessibilityHint("Prepare a question about " + step.title)
            }
        } else {
            NavigationLink(value: Destination.record(item.id)) { Text("Review course") }
        }
    }
}
