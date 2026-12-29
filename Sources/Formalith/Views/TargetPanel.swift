import SwiftUI

struct TargetPanel: View {
    @EnvironmentObject var desk: Desk
    @Environment(\.dismiss) private var dismiss
    let item: Saved
    let project: Project
    @State private var reading = ""
    @State private var assessment = "Open question"
    @State private var reason = ""
    private var checked: (Saved, ResultRecord)? {
        desk.state.results(for: item.id).first { $0.1.input?.revision == item.revision && $0.1.action == "Lean check" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            SheetTop("Compare the statements")
            if let claim = project.basis {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Original · \(desk.state.caption(claim))").subhead()
                        if let digest = claim.region?.snapshot { ImageArtifact(name: "Selection.png", digest: digest) }
                        if let text = claim.quote.nonempty ?? reading.nonempty { MathPaper(text, size: 14, reading: true) }
                        if desk.state.current[claim.record]?.revision != claim.revision {
                            Badge("The source has a later version", .rust)
                        }
                        Divider()
                        Text("Requested Lean type").subhead()
                        Text(verbatim: project.proofTarget?.nonempty ?? "No independent type set").font(.body.monospaced())
                        if let (_, result) = checked {
                            Text("Observed check · \(result.state.rawValue)").subhead()
                            Text(verbatim: (result.readerOutput + "\n" + result.diagnostics).trimmed)
                                .font(.callout.monospaced()).textSelection(.enabled)
                        } else {
                            Text("There is no check for this project revision.").foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 285).tableSurface()
                Text("Check the binders, hypotheses and conclusion. Lean can check a formal type. You decide whether it represents this passage.")
                Picker("Your reading", selection: $assessment) {
                    ForEach(["Open question", "Matches", "Weaker", "Stronger", "Different"], id: \.self) { Text($0) }
                }.pickerStyle(.segmented)
                LabeledText("Why", $reason, "Which assumption or conclusion matters here?", lines: 3)
                HStack {
                    Button("Discuss differences") {
                        dismiss()
                        desk.extraContext.insert(item.id)
                        if let checked { desk.extraContext.insert(checked.0.id) }
                        desk.askAbout(claim, "Compare the original claim with the recorded Lean declaration, binder by binder. Identify any change in meaning.", mode: .proof)
                    }
                    Spacer()
                    Button("Save comparison") { keep(claim) }.disabled(reason.nonempty == nil)
                }
            }
        }.sheetSurface(690)
            .task {
                guard let ref = project.basis, ref.quote.isEmpty, let library = desk.library else { return }
                reading = (try? await Task.detached {
                    let entry = try library.dereference(ref)
                    if let source = entry.record.content.source, let page = ref.page {
                        return try library.text(from: source, page: page).clipped(7000)
                    }
                    return entry.record.text.clipped(5000)
                }.value) ?? "Original passage unavailable."
            }
    }

    private func keep(_ claim: Reference) {
        desk.attempt {
            let file = item.reference(file: project.root)
            var blocks = [
                Block(role: .heading, text: item.title, citations: [claim]),
                Block(role: .code, text: project.declaration + " : " + (project.proofTarget ?? "Unspecified"), citations: [file])
            ]
            if let (entry, result) = checked {
                blocks.append(Block(role: .observation, text: "\(result.state.rawValue) · \(result.readerOutput)", citations: [entry.ref], author: "Lean"))
            }
            blocks.append(Block(role: .observation, text: "\(assessment) · \(reason.trimmed)", premises: [
                Premise(reference: claim, reason: "Revisit the interpretation when the source changes."),
                Premise(reference: file, reason: "Recheck the declaration after project edits.")
            ]))
            let note = Note(type: .argument, originGoal: desk.goal, blocks: blocks, sources: [claim, file])
            let saved = try desk.add(Record(title: "Statement comparison · \(item.title)", content: .note(note),
                                            goals: item.record.goals, subjects: item.record.subjects), navigate: false)
            dismiss()
            desk.visit(.item(saved.id))
        }
    }
}
