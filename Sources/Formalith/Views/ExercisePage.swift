import SwiftUI

struct ExercisePage: View {
    @EnvironmentObject var desk: Desk
    @Environment(\.documentSize) private var space
    let item: Saved
    @Binding var exercise: Exercise
    @State private var reveal = false
    @State private var editing = false
    @State private var preview = false
    @State private var newHint = ""
    @AppStorage("note.font") private var size = TextSize.note

    private var layout: AnyLayout {
        space.width < 550 ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
    }

    var body: some View {
        ScrollViewReader { scroll in
            PaperScroll {
                HStack {
                    Badge(exercise.open ? "Open problem" : "Closed")
                    if let ref = exercise.source { ReferenceButton(ref: ref) }
                    Spacer()
                    Button(editing ? "Done" : "Edit exercise") { editing.toggle() }
                        .disabled(editing && exercise.prompt.trimmed.isEmpty)
                }
                TextField("Exercise title", text: desk.binding(item, \.title), axis: .vertical).textFieldStyle(.plain).serif(26)
                if editing || exercise.prompt.isEmpty {
                    questionEditor
                } else {
                    MathPaper(sections: exercise.reading(showSolution: reveal).map { PaperSection(source: $0.markdown) },
                              size: size + 1)
                    if let source = exercise.source, source.region != nil || source.unit != nil || !source.quote.isEmpty {
                        ExerciseOriginal(reference: source) { ref in
                            let library = try desk.store()
                            return try await Task.detached(priority: .userInitiated) {
                                try library.exerciseReadings(for: ref)
                            }.value
                        } open: { desk.openReference($0) }
                    }
                    assistance
                    Divider()
                    work
                    discussions(nil)
                    if !exercise.attempts.isEmpty {
                        SectionTitle("Previous attempts", exercise.attempts.count)
                        ForEach(exercise.attempts.reversed()) { attempt in
                            history(attempt).id(attempt.id)
                        }
                    }
                }
            }
            .onAppear { editing = exercise.prompt.isEmpty }
            .onChange(of: desk.location.anchor, initial: true) { _, ref in
                if ref?.record == item.id, let block = ref?.block { scroll.scrollTo(block, anchor: .top) }
            }
        }
    }

    @ViewBuilder private var questionEditor: some View {
        LabeledText("Question", $exercise.prompt, "Give the hypotheses and what must be shown", lines: 3)
        HStack {
            SourceMenu(sources: desk.state.records(.source)) { exercise.source = $0 }
            if exercise.source != nil { Button("Unlink") { exercise.source = nil } }
        }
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
        Text("Keep this blank for open questions. The saved solution stays out of automatic chat context.")
            .font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder private var assistance: some View {
        layout {
            if let next = exercise.nextHint {
                Button("Next hint") { exercise.working.showHint(next) }
            }
            Button("Ask for a hint") {
                ask(nil, "Give me one hint. Leave the conclusion for me to work out.", .hint)
            }
            if !exercise.solution.isEmpty {
                Button(reveal ? "Hide solution" : "Show solution") {
                    reveal.toggle()
                    if reveal { exercise.working.showSolution() }
                }
            }
        }
    }

    @ViewBuilder private var work: some View {
        layout {
            SectionTitle("Attempt \(exercise.attempts.count + 1)")
            Picker("Help used", selection: $exercise.working.support) {
                ForEach(exercise.working.available, id: \.self) { value in Text(value.label).tag(value) }
            }.fixedSize()
            Spacer()
            Button(preview ? "Write" : "Preview") { preview.toggle() }.disabled(exercise.working.work.isEmpty && !preview)
        }
        if preview { MathPaper(exercise.working.work, size: size, reading: true) }
        else { LabeledText("Your argument", $exercise.working.work, "Use Markdown and LaTeX. Drafts save as you write.", lines: 5) }
        layout {
            HStack {
                Button("Save attempt") { submit(false) }
                Button("Save and check") { submit(true) }.buttonStyle(.borderedProminent)
                    .help("Save your attempt and prepare a question in the main chat.")
            }.disabled(exercise.working.work.trimmed.isEmpty)
            Spacer()
            Button(exercise.open ? "Close problem" : "Reopen") { exercise.open.toggle() }
        }
    }

    private func history(_ attempt: Exercise.Attempt) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(attempt.date, format: .dateTime.day().month().year().hour().minute()).subhead()
                Spacer()
                Badge((attempt.support ?? .unspecified).label)
            }
            if let past = attempt.question, past != exercise.prompt {
                DisclosureGroup("Earlier question") { MathPaper(past) }
            }
            if let source = attempt.source, source != exercise.source { ReferenceButton(ref: source) }
            if let hints = attempt.hints, !hints.isEmpty {
                DisclosureGroup("Hints used · \(hints.count)") { MathPaper(hints.joined(separator: "\n\n")) }
            }
            MathPaper(attempt.work, size: size)
            discussions(attempt.id)
            let feedback = Binding(get: {
                exercise.attempts.first { $0.id == attempt.id }?.feedback ?? ""
            }, set: { text in
                if let index = exercise.attempts.firstIndex(where: { $0.id == attempt.id }) {
                    exercise.attempts[index].feedback = text
                }
            })
            TextField("What did you learn? Where did it break down?", text: feedback, axis: .vertical).field()
            layout {
                Button("Continue this attempt") { desk.attempt { try exercise.resume(attempt); preview = false } }
                    .disabled(!exercise.working.work.trimmed.isEmpty)
                Button("Check reasoning") { check(attempt) }
                Button("Develop as a note") { develop(attempt) }
            }.buttonStyle(.link)
        }.tableSurface()
    }

    @ViewBuilder private func discussions(_ attempt: UUID?) -> some View {
        ForEach(desk.state.records(.conversation)) { chat in
            let turns = chat.record.content.conversation?.turns.filter {
                $0.passage?.record == item.id && $0.passage?.block == attempt && !$0.answer.isEmpty
            } ?? []
            ForEach(turns) { turn in
                DisclosureGroup(turn.mode.rawValue + " · " + turn.question.clipped(70)) {
                    VStack(alignment: .leading) {
                        Text("Agent · " + turn.status.rawValue).subhead()
                        MathPaper(turn.reviewedAnswer, reading: true, links: turn.inlineLinks)
                        ReferenceButton(ref: chat.reference(block: turn.id, quote: turn.question))
                    }
                }
            }
        }
    }

    private func submit(_ discuss: Bool) {
        desk.attempt {
            let attempt = try exercise.submit()
            try desk.flush()
            reveal = false
            preview = false
            if discuss { check(attempt) }
        }
    }

    private func check(_ attempt: Exercise.Attempt) {
        ask(attempt, "Check my argument and explain the first gap, if any. Let me repair it before giving a solution.", .proof)
    }

    private func ask(_ attempt: Exercise.Attempt?, _ text: String, _ mode: TutorMode) {
        desk.attempt {
            try desk.flush()
            let current = try desk.store().get(item.id)
            let ref = current.reference(block: attempt?.id, quote: attempt?.summary ?? exercise.prompt)
            desk.askAbout(ref, text, mode: mode)
        }
    }

    private func develop(_ attempt: Exercise.Attempt) {
        desk.attempt {
            try desk.flush()
            let source = try desk.store().get(item.id).reference(block: attempt.id, quote: attempt.summary)
            let refs = [source, attempt.source].compactMap { $0 }
            var blocks = [Block(role: .question, text: attempt.question ?? exercise.prompt, citations: refs),
                          Block(role: .proof, text: attempt.work, citations: [source])]
            if !attempt.feedback.isEmpty { blocks.append(Block(role: .observation, text: attempt.feedback)) }
            let note = Note(type: .argument, originGoal: desk.goal, blocks: blocks, sources: refs, draft: true)
            _ = try desk.add(Record(title: item.title + " · Argument", content: .note(note),
                                    goals: item.record.goals, subjects: item.record.subjects))
        }
    }
}
