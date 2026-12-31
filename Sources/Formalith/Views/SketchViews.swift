import SwiftUI

extension Desk {
    func newSketch(goal: UUID? = nil, origin: Reference? = nil) {
        guard let library else { return }
        let grid = UserDefaults.standard.object(forKey: "ink.grid") as? Bool ?? true
        let topic = goal.flatMap { state.current[$0]?.record.displayTitle }
        panel = .drawing(SketchDraft(workspace: library.id, title: topic.map { "Sketch · " + $0 } ?? "Sketch",
                                   grid: grid, goal: goal, origin: origin))
    }

    func beginDrawing() {
        guard drawing == nil else { return }
        attempt {
            try flush()
            let storage = try store()
            if let sketch {
                drawing = try storage.sketchDraft(for: storage.dereference(sketch))
                return
            }
            let last = chat?.record.content.conversation?.turns.last(where: { $0.status == .finished })
            let origin = nextContext.selection ?? last.flatMap { chat?.reference(block: $0.id) }
            let title = origin.flatMap { state.current[$0.record]?.record.displayTitle } ?? goal.flatMap { state.current[$0]?.record.displayTitle }
            let grid = UserDefaults.standard.object(forKey: "ink.grid") as? Bool ?? true
            drawing = SketchDraft(workspace: storage.id, title: title.map { "Sketch · " + $0 } ?? "Sketch",
                                  grid: grid, goal: goal, origin: origin)
        }
    }

    func attachDrawing(_ draft: SketchDraft) {
        attempt {
            try flush()
            let item = try store().saveSketch(draft)
            accept(item)
            sketch = item.ref
            drawing = nil
            focusAgent()
        }
    }

    func editDrawing(_ id: UUID) {
        attempt {
            try flush()
            guard let item = state.current[id] else { throw Problem.message("Reopen the note before drawing.") }
            var draft = try store().sketchDraft(for: item)
            if item.record.content.note?.sketch == nil { draft.grid = UserDefaults.standard.object(forKey: "ink.grid") as? Bool ?? true }
            panel = .drawing(draft)
        }
    }
}

struct NoteDrawing: View {
    @EnvironmentObject private var desk: Desk
    @State var draft: SketchDraft
    var attached: ((Saved) throws -> Void)?
    var cancel: (() -> Void)?
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SketchPad(draft: $draft, saveLabel: attached == nil ? "Save" : "Save & attach", cancel: cancel ?? { desk.panel = nil }) { page in
                do {
                    try desk.flush()
                    let item = try desk.store().saveSketch(page)
                    desk.accept(item)
                    if let attached { try attached(item); return }
                    desk.panel = nil
                    if page.base == nil { desk.visit(.item(item.id)) }
                } catch { errorMessage = error.localizedDescription }
            }
            if let errorMessage { Text(errorMessage).foregroundStyle(Color.rust) }
        }.padding(20).frame(width: min(950, max(490, desk.viewport.width - 100)),
                            height: min(680, max(365, desk.viewport.height - 110)))
    }
}

struct SketchImage: View {
    @EnvironmentObject private var desk: Desk
    let sketch: Sketch

    var body: some View {
        SketchThumbnail(sketch: sketch) { value, dark in
            let library = try desk.store()
            return try await Task.detached { try library.preview(value, dark: dark) }.value
        }
    }
}

struct SketchLink: View {
    @EnvironmentObject private var desk: Desk
    let reference: Reference
    @State private var sketch: Sketch?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let sketch {
                Button { desk.openReference(reference) } label: {
                    SketchImage(sketch: sketch).frame(maxWidth: 280, maxHeight: 175)
                }.buttonStyle(.plain).help("Read this exact sketch beside the conversation")
            }
            ReferenceButton(ref: reference)
        }.task(id: reference) {
            let library = desk.library
            let sketch = await Task.detached { try? library?.dereference(reference).record.content.note?.sketch }.value
            if !Task.isCancelled { self.sketch = sketch }
        }
    }
}

struct AttachedSketch: View {
    @EnvironmentObject private var desk: Desk
    let reference: Reference

    var body: some View {
        HStack {
            Button { desk.beginDrawing() } label: {
                Label(desk.state.caption(reference), systemImage: "pencil.tip.crop.circle").lineLimit(1)
            }.buttonStyle(.link).help("Edit this sketch")
            Spacer()
            Text("Saved in Notes · PNG attached").font(.caption).foregroundStyle(.secondary)
            Glyph("Remove from message", "xmark") { desk.sketch = nil }
        }
    }
}
