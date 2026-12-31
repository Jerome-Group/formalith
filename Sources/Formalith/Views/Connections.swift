import SwiftUI

struct LinkPanel: View {
    @EnvironmentObject var desk: Desk
    var from: Reference
    @State private var other: UUID?
    @State private var section: UUID?
    @State private var kind = Relation.Kind.related
    @State private var reason = ""
    @State private var tentative = false
    private var target: Saved? { other.flatMap { desk.state.current[$0] } }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetTop("Connect passages")
            Text(mathLabel: desk.state.caption(from)).fontWeight(.medium)
            Picker("Relationship", selection: $kind) { ForEach(Relation.Kind.allCases, id: \.self) { Text($0.rawValue) } }
            RecordPicker(label: "To", entries: desk.state.active.filter { ![.proposal, .relation].contains($0.kind) }, selection: $other)
            if let note = target?.record.content.note {
                Picker("Section", selection: $section) {
                    Text("Whole note").tag(UUID?.none)
                    ForEach(note.blocks) { block in Text(block.text.clipped(60)).tag(Optional(block.id)) }
                }
            }
            LabeledText("Reason", $reason, "Explain the connection without assuming the same hypotheses", lines: 3)
            Toggle("Tentative", isOn: $tentative)
            Text("Use Add premise in a proof to record a logical dependency.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Save link") { save() }.keyboardShortcut(.defaultAction).disabled(other == nil || reason.trimmed.isEmpty)
            }
        }.sheetSurface(545).onChange(of: other) { _, _ in section = nil }
    }
    private func save() {
        guard let target else { return }
        desk.attempt {
            let quote = target.record.content.note?.blocks.first(where: { $0.id == section })?.text ?? ""
            let value = Relation(from: from, to: target.reference(block: section, quote: quote), kind: kind, tentative: tentative, reason: reason)
            let title = desk.state.name(from.record) + " ↔ " + target.title
            try desk.add(Record(title: title.clipped(300), content: .relation(value), goals: desk.goal.map { [$0] } ?? []), navigate: false)
            desk.panel = nil
        }
    }
}

struct RelationPage: View {
    @EnvironmentObject var desk: Desk
    var item: Saved
    @Binding var relation: Relation
    var body: some View {
        PaperScroll {
            Text("Connection").serif(27)
            if relation.tentative { Badge("Tentative", .rust) }
            ReferenceButton(ref: relation.from)
            Picker("Relationship", selection: $relation.kind) { ForEach(Relation.Kind.allCases, id: \.self) { Text($0.rawValue) } }
            ReferenceButton(ref: relation.to)
            LabeledText("Why these are related", $relation.reason, lines: 4)
            Toggle("Tentative relationship", isOn: $relation.tentative)
            Text("Confirming a link records your interpretation. A mathematical dependency needs its own premise and evidence.").foregroundStyle(.secondary)
            Button("Show attention map") { desk.visit(.map(desk.goal)) }
        }
    }
}
