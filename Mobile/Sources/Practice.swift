import SwiftUI

struct Practice: View {
    @Environment(MobileWorkspace.self) private var workspace
    @Environment(ReadingPath.self) private var path
    let saved: Saved
    let exercise: Exercise
    let focus: UUID?
    let current: Bool
    @State private var writing: Saved?
    @State private var showingSolution = false

    private var passages: [MathPart] {
        if focus != nil { return [MathPart(exercise.prompt)] }
        return exercise.reading(showSolution: current && showingSolution, includeWork: true).map { MathPart($0.markdown) }
    }

    var body: some View {
        Panel {
            MathText(parts: passages)
            if let source = exercise.source {
                if source.region != nil || source.unit != nil || !source.quote.isEmpty {
                    ExerciseOriginal(reference: source) { ref in
                        try await workspace.disk.exerciseReadings(for: ref)
                    } open: { path.follow($0) }
                }
                if path.canReturn(from: saved.id, to: source), let paper = workspace.state.current[source.record],
                   paper.revision == source.revision {
                    Button(MathLabel.plain(paper.title), systemImage: "arrow.uturn.backward") { path.pages.removeLast() }
                        .accessibilityHint("Return to the reading")
                        .font(.subheadline)
                } else {
                    ReferenceLink(reference: source, compact: true)
                }
            }
        }
        if current, exercise.prompt.nonempty != nil {
            controls.disabled(workspace.busy)
        } else if workspace.state.current[saved.id] != nil {
            NavigationLink("Open current exercise", value: Destination.record(saved.id))
                .buttonStyle(.bordered)
        }
        ForEach(exercise.attempts.reversed().filter { focus == nil || focus == $0.id }) { attempt in
            Panel {
                Subtitle(attempt.date.formatted(date: .abbreviated, time: .shortened) + " · " + (attempt.support ?? .unspecified).label)
                MathText(parts: reading(attempt))
                if let source = attempt.source, source != exercise.source { ReferenceLink(reference: source) }
                if current {
                    Button("Check my reasoning", systemImage: "bubble.left.and.text.bubble.right") { ask(about: attempt) }
                        .disabled(workspace.busy)
                }
                if current, exercise.working.work.trimmed.isEmpty {
                    Button("Continue this attempt") {
                        update { try $0.resume(attempt) }
                    }
                }
            }
        }
    }

    private func reading(_ attempt: Exercise.Attempt) -> [MathPart] {
        var parts = [MathPart]()
        if let previous = attempt.question, previous != exercise.prompt {
            parts.append(MathPart("#### Earlier question\n\n" + previous))
        }
        parts.append(MathPart(attempt.work))
        if let feedback = attempt.feedback.nonempty { parts.append(MathPart("#### Feedback\n\n" + feedback)) }
        return parts
    }

    @ViewBuilder private var controls: some View {
        HStack {
            if let next = exercise.nextHint {
                Button("Next hint") { update { $0.working.showHint(next) } }
                    .buttonStyle(.bordered)
            }
            Button(exercise.working.work.trimmed.isEmpty ? "Write attempt" : "Continue writing") { writing = saved }
                .primaryActionStyle()
        }
        .controlSize(.large)
        .sheet(item: $writing) { entry in
            if let question = entry.record.content.exercise {
                AttemptPage(saved: entry, exercise: question)
            }
        }
        Button("Ask for a hint", systemImage: "lightbulb") { ask() }
            .accessibilityHint("Prepare a question about this exercise without sending")
        if exercise.solution.nonempty != nil {
            Button(showingSolution ? "Hide solution" : "Show solution") {
                if exercise.working.openedSolution { showingSolution.toggle() }
                else { update(reveal: true) { $0.working.showSolution() } }
            }
        }
        if exercise.working.minimum == .unspecified {
            Subtitle("Opening hints or the solution saves the help used with your draft.")
        } else {
            Subtitle("Draft · " + exercise.working.support.label)
        }
    }

    private func ask(about attempt: Exercise.Attempt? = nil) {
        do {
            let state = workspace.state
            guard state.current[saved.id]?.revision == saved.revision,
                  state.waiting[saved.id] == nil, state.conflicts[saved.id] == nil else {
                throw Problem.message("Open the current exercise before asking.")
            }
            let courses = saved.record.goals.filter { state.current[$0]?.record.content.goal?.kind == .course }
            let previous = path.pages.reversed().compactMap { page -> UUID? in
                guard case .record(let id, _) = page, courses.contains(id) else { return nil }
                return id
            }.first
            let goal = previous ?? (courses.count == 1 ? courses.first : nil)
            let course = try CourseDiscussion.practice(saved, goal: goal, in: state)
            let record = course?.record ?? Record(title: saved.title,
                content: .conversation(Dialogue(origin: saved.ref, mode: attempt == nil ? .hint : .proof)),
                goals: saved.record.goals, subjects: saved.record.subjects)
            path.newConversation = RecordDraft(record: record, base: course?.existing?.revision,
                                               practice: saved.reference(block: attempt?.id))
        } catch { workspace.alert = error.localizedDescription }
    }

    private func update(reveal: Bool = false, _ change: (inout Exercise) throws -> Void) {
        var value = exercise
        do { try change(&value) } catch { workspace.alert = error.localizedDescription; return }
        Task {
            if await workspace.store(value, over: saved) { showingSolution = reveal }
        }
    }
}

private struct AttemptPage: View {
    @Environment(MobileWorkspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    let saved: Saved
    let exercise: Exercise
    @State private var draft: Exercise.Draft
    @State private var failure: String?

    init(saved: Saved, exercise: Exercise) {
        self.saved = saved
        self.exercise = exercise
        _draft = State(initialValue: exercise.working)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section { MathText(exercise.prompt) }
                Section("Your argument") {
                    TextEditor(text: $draft.work)
                        .frame(minHeight: 144)
                        .accessibilityLabel("Your argument")
                    Picker("Help used", selection: $draft.support) {
                        ForEach(draft.available, id: \.self) { support in Text(support.label).tag(support) }
                    }
                    Button("Save attempt") { save(submit: true) }
                        .disabled(draft.work.trimmed.isEmpty)
                }
                if let failure { Text(failure).foregroundStyle(.red) }
            }
            .navigationTitle("Attempt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save draft") { save(submit: false) } }
            }
            .disabled(workspace.busy)
        }
        .interactiveDismissDisabled(draft != exercise.working)
    }

    private func save(submit: Bool) {
        var value = exercise
        value.working = draft
        if submit {
            do { try value.submit() } catch { failure = error.localizedDescription; return }
        }
        Task {
            if await workspace.store(value, over: saved) { dismiss() }
            else { failure = workspace.alert; workspace.alert = nil }
        }
    }
}

private extension MobileWorkspace {
    func store(_ value: Exercise, over saved: Saved) async -> Bool {
        var record = saved.record
        record.content = .exercise(value)
        return await run { try await disk.save(record, base: saved.revision) }
    }
}
