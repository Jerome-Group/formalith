import SwiftUI

struct GatherPanel: View {
    @EnvironmentObject private var desk: Desk
    let initial: UUID?
    @State private var selected: [Saved] = []
    @State private var destination: UUID?
    @State private var title = ""
    @State private var all = false
    @State private var query = ""
    @State private var review = false
    @State private var preview = false
    @State private var id = UUID()
    private var previous: Saved? { destination.flatMap { desk.state.current[$0] } }
    private var mustReview: Bool {
        let options = AgentOptions.load()
        return options.reviewChanges || options.reviewDrafts
    }

    private var candidates: [Saved] {
        desk.state.active.filter { item in
            guard [.conversation, .annotation, .result].contains(item.kind) else { return false }
            return (all || item.record.belongs(to: desk.goal)) &&
                (query.isEmpty || item.title.localizedCaseInsensitiveContains(query) || item.record.text.localizedCaseInsensitiveContains(query))
        }
    }

    private func collection() throws -> StudyCollection {
        guard destination == nil || previous != nil else { throw Problem.message("Choose the destination again.") }
        return try StudyCollection(items: selected, title: title, goal: desk.goal, appendingTo: previous, id: id)
    }

    var body: some View {
        let result = Result { try collection() }
        VStack(alignment: .leading, spacing: 13) {
            SheetTop("Collect existing work")
            Text("Build one editable draft with links to the original turns, passages and results. This runs locally and skips repeated turns and unfinished responses.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            RecordPicker(label: "Append to", entries: desk.state.records(.note, goal: desk.goal), selection: $destination)
            if destination == nil { TextField("Title of new draft", text: $title).textFieldStyle(.roundedBorder) }
            HStack {
                TextField("Filter chats, annotations and runs", text: $query).textFieldStyle(.roundedBorder).disabled(preview)
                if desk.goal != nil { Toggle("All goals", isOn: $all).disabled(preview) }
                Toggle("Preview", isOn: $preview).toggleStyle(.button)
            }
            ScrollView {
                if preview {
                    if let record = try? result.get().record, let note = record.content.note {
                        MathPaper(note.blocks.dropFirst(previous?.record.content.note?.blocks.count ?? 0)
                            .map { $0.markdown }.joined(separator: "\n\n"), size: 14, reading: true)
                    }
                } else {
                    LazyVStack(alignment: .leading, spacing: 9) {
                        if candidates.isEmpty { Text("No matches in this view.").foregroundStyle(.secondary) }
                        ForEach(candidates) { item in
                            HStack {
                                let index = selected.firstIndex(where: { $0.id == item.id })
                                Toggle(isOn: Binding(get: { index != nil }, set: { enabled in
                                    selected.removeAll { $0.id == item.id }
                                    if enabled { selected.append(item) }
                                })) {
                                    Label(MathLabel.plain(item.title), systemImage: item.kind.symbol).lineLimit(1)
                                }.disabled(index == nil && selected.count >= 24)
                                Spacer()
                                if let index { Text("#\(index + 1)").foregroundStyle(Color.jade) }
                                Text(item.date, style: .date).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }.frame(height: min(275, desk.viewport.height * 0.32)).tableSurface()
            HStack {
                Text("\(selected.count) of 24 selected").monospacedDigit()
                if !selected.isEmpty { Button("Clear") { selected = []; preview = false }.buttonStyle(.link) }
                Spacer()
                switch result {
                case .failure(let error):
                    if !selected.isEmpty { Text(error.localizedDescription).foregroundStyle(Color.rust).lineLimit(2) }
                case .success(let batch): Text("\(batch.entries) entries · \(batch.skipped) skipped")
                }
            }.font(.callout)
            HStack {
                Toggle("Send to Review first", isOn: $review).disabled(mustReview)
                Spacer()
                Button("Cancel") { desk.panel = nil }.keyboardShortcut(.cancelAction)
                Button(review ? "Prepare draft" : destination == nil ? "Create draft" : "Append entries") {
                    desk.attempt {
                        let batch = try result.get()
                        try desk.flush()
                        let saved = try batch.save(in: desk.store(), review: review || mustReview)
                        desk.panel = nil
                        desk.accept(saved)
                        desk.visit(.item(saved.id))
                    }
                }.keyboardShortcut(.defaultAction).disabled((try? result.get()) == nil)
            }
        }.sheetSurface(660).onAppear {
            review = mustReview
            title = (desk.goal.flatMap { desk.state.current[$0]?.title } ?? "Study") + " · Collected notes"
            if let initial, let item = desk.state.current[initial] { selected = [item] }
        }
    }
}
