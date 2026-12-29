import SwiftUI

struct Practice: View {
    @Environment(MobileWorkspace.self) private var workspace
    let saved: Saved
    let exercise: Exercise
    let focus: UUID?
    let current: Bool
    @State private var writing: Saved?
    @State private var showingSolution = false

    var body: some View {
        Panel {
            MathText(exercise.prompt)
            if let source = exercise.source { ReferenceLink(reference: source) }
            if focus == nil, let draft = exercise.draft {
                if draft.work.nonempty != nil {
                    SectionTitle("Draft")
                    MathText(draft.work)
                }
                ForEach(Array(draft.hints.enumerated()), id: \.offset) { index, hint in
                    Divider()
                    Subtitle("Hint \(index + 1)")
                    MathText(hint)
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
                if let question = attempt.question, question != exercise.prompt { MathText(question) }
                MathText(attempt.work)
                if let source = attempt.source, source != exercise.source { ReferenceLink(reference: source) }
                if attempt.feedback.nonempty != nil { MathText(attempt.feedback) }
                if current, exercise.working.work.trimmed.isEmpty {
                    Button("Continue this attempt") {
                        update { try $0.resume(attempt) }
                    }
                }
            }
        }
    }

    @ViewBuilder private var controls: some View {
        HStack {
            if let next = exercise.nextHint {
                Button("Next hint") { update { $0.working.showHint(next) } }
                    .buttonStyle(.bordered)
            }
            Button(exercise.working.work.trimmed.isEmpty ? "Write attempt" : "Continue writing") { writing = saved }
                .foregroundStyle(Theme.paper)
                .buttonStyle(.borderedProminent)
        }
        .controlSize(.large)
        .sheet(item: $writing) { entry in
            if let question = entry.record.content.exercise {
                AttemptPage(saved: entry, exercise: question)
            }
        }
        if exercise.solution.nonempty != nil {
            Button(showingSolution ? "Hide solution" : "Show solution") {
                if exercise.working.openedSolution { showingSolution.toggle() }
                else { update(reveal: true) { $0.working.showSolution() } }
            }
            if showingSolution, exercise.working.openedSolution { Panel { MathText(exercise.solution) } }
        }
        if exercise.working.minimum == .unspecified {
            Subtitle("Opening hints or the solution saves the help used with your draft.")
        } else {
            Subtitle("Draft · " + exercise.working.support.label)
        }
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
