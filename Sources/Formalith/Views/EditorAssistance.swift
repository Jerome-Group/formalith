import SwiftUI
import Providers

@MainActor
final class EditorAssistance: ObservableObject {
    @Published private(set) var suggestion: Insertion?
    @Published private(set) var pending = false
    private var ticket = UUID()
    private var recent: RecentInsertion?
    private var delay: Task<Void, Never>?
    private var cancel: (() -> Void)?
    private weak var editor: CodeTextView?
    private var nextAutomatic = ContinuousClock.now
    private(set) var inserting = false

    func dismiss() {
        delay?.cancel()
        delay = nil
        cancel?()
        cancel = nil
        ticket = UUID()
        if editor?.ghost != nil { editor?.ghost = nil }
        if pending { pending = false }
        if suggestion != nil { suggestion = nil }
    }

    func suggestOrInsert(_ id: UUID, desk: Desk, cursor: EditorCursor, file: String? = nil, block: UUID? = nil) {
        if suggestion != nil {
            insert(desk: desk, cursor: cursor)
        } else if !pending {
            request(id, desk: desk, cursor: cursor, file: file, block: block)
        }
    }

    func request(_ id: UUID, desk: Desk, cursor: EditorCursor, file: String? = nil,
                 block: UUID? = nil, automatic: Bool = false) {
        dismiss()
        guard let view = cursor.text, !view.hasMarkedText(), view.selectedRange().length == 0 else {
            if !automatic { desk.tell("Place the insertion point in editable text first.") }
            return
        }
        let offset = view.selectedRange().location
        let source = view.string
        let tag = ticket
        let options = AgentOptions.load().forWriting()
        editor = view
        delay = Task { [weak self, weak view] in
            if automatic {
                do { try await Task.sleep(for: .milliseconds(1400)) } catch { return }
            }
            guard let self, let view, cursor.text === view, tag == self.ticket, view.window != nil,
                  view.selectedRange() == NSRange(location: offset, length: 0), desk.selected?.id == id,
                  source == view.string, !Task.isCancelled else { return }
            if automatic {
                guard ContinuousClock.now >= self.nextAutomatic,
                      UserDefaults.standard.bool(forKey: "editor.preview") else { return }
                self.nextAutomatic = .now + .seconds(12)
            }
            self.pending = true
            let job = desk.perform("Suggest insertion", record: id, finish: { [weak self] in
                if let self, self.ticket == tag {
                    self.pending = false
                    self.cancel = nil
                }
            }) { library in
                do {
                    let item = try library.get(id)
                    guard try InsertionRequest.source(item, file: file, block: block) == source else {
                        throw Problem.message("The document changed. Choose the position again.")
                    }
                    let request = try InsertionRequest(item: item, file: file, block: block, offset: offset)
                    let current = AgentOptions.load().forWriting()
                    guard current.route == options.route, current.suggestions == options.suggestions,
                          !desk.excludedContext.contains(id), !item.record.refers(to: desk.excludedContext) else {
                        throw Problem.message("Check your model and excluded documents before asking for a suggestion.")
                    }
                    let result: Insertion
                    if let hit = self.recent?.lookup(request, workspace: library.id, options: options) {
                        result = hit
                    } else {
                        result = try await request.complete(options: options, workspace: library.id, goal: desk.goal)
                    }
                    try Task.checkCancellation()
                    guard self.ticket == tag, cursor.text === view, view.window != nil, view.string == source,
                          view.selectedRange() == NSRange(location: offset, length: 0), desk.selected?.id == id,
                          try library.get(id).revision == item.revision, !desk.dirty.contains(id) else { return }
                    if result.execution != nil, !result.reused {
                        self.recent = RecentInsertion(result, workspace: library.id, options: options)
                    }
                    self.suggestion = result
                    view.ghost = result
                } catch {
                    if !automatic && !Task.isCancelled { throw error }
                }
            }
            self.cancel = desk.jobs.first { $0.id == job }?.cancel
        }
    }

    func insert(desk: Desk, cursor: EditorCursor) {
        guard let suggestion else { return }
        defer { dismiss() }
        let ref = suggestion.target
        desk.attempt {
            try desk.flush()
            let current = try desk.store().get(ref.record)
            guard current.revision == ref.revision, desk.selected?.id == ref.record,
                  let view = cursor.text, editor === view, !view.hasMarkedText(),
                  view.selectedRange() == NSRange(location: suggestion.offset, length: 0),
                  try InsertionRequest.source(current, file: ref.file, block: ref.block) == view.string else {
                throw Problem.message("The text or insertion point changed. Request a fresh suggestion.")
            }
            inserting = true
            defer { inserting = false }
            cursor.insert(suggestion.text)
            let author = "You with \(suggestion.execution?.model ?? "Formalith")"
            if let section = ref.block {
                desk.mutate(ref.record) { record in
                    guard var note = record.content.note, let index = note.blocks.firstIndex(where: { $0.id == section }) else { return }
                    note.blocks[index].author = author
                    record.content = .note(note)
                }
            }
            try desk.flush(assisted: ref.record, by: author)
        }
    }
}

struct InsertionBar: View {
    @EnvironmentObject var desk: Desk
    @ObservedObject var assist: EditorAssistance
    let cursor: EditorCursor

    init(_ cursor: EditorCursor) {
        self.cursor = cursor
        assist = cursor.assistance
    }

    var body: some View {
        if let suggestion = assist.suggestion {
            VStack(alignment: .leading, spacing: 6) {
                ScrollView { Text(verbatim: suggestion.text).font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 64)
                HStack {
                    Text(suggestion.label).font(.caption.monospacedDigit()).lineLimit(2).help(suggestion.label)
                    Spacer()
                    Button("Dismiss") { assist.dismiss() }
                    Button("Insert") { assist.insert(desk: desk, cursor: cursor) }
                        .help("Insert at the cursor · ⌥⌘Return")
                }
            }.padding(9).background(Color.chalk)
        } else if assist.pending {
            HStack {
                ProgressView().controlSize(.mini)
                Text("Suggesting…").font(.callout)
                Spacer()
                Button("Cancel") { assist.dismiss() }.buttonStyle(.plain)
            }.padding(.horizontal, 10).frame(height: 28).background(Color.chalk)
        }
    }
}
