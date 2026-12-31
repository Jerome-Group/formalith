import SwiftUI

extension MobileWorkspace {
    func newDrawing(goal: UUID? = nil, origin: Reference? = nil) -> SketchDraft? {
        guard let folder else { return nil }
        let label = origin.flatMap { state.current[$0.record]?.record.displayTitle }
        return SketchDraft(workspace: folder.id, title: label.map { "Sketch · " + $0 } ?? "Sketch",
                           grid: UserDefaults.standard.object(forKey: "ink.grid") as? Bool ?? true, goal: goal, origin: origin)
    }

    func editDrawing(_ item: Saved) {
        Task {
            do {
                let draft = try await disk.drawing(for: item)
                if folder?.id == draft.workspace { drawing = draft }
            } catch { alert = error.localizedDescription }
        }
    }
}

struct MobileSketchPad: View {
    @Environment(MobileWorkspace.self) private var workspace
    @State var draft: SketchDraft
    var label: String
    let close: (Saved?) -> Void
    @State private var failure: String?
    @State private var saving = false
    @Environment(\.verticalSizeClass) private var heightClass
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SketchPad(draft: $draft, saveLabel: label, cancel: { close(nil) }) { page in
                guard !saving else { return }
                saving = true
                Task {
                    defer { saving = false }
                    do {
                        let (session, saved) = try await workspace.disk.saveDrawing(page)
                        if workspace.folder?.id == session.folder.id {
                            workspace.accept(session)
                            workspace.opened(saved)
                            close(saved)
                        }
                    } catch { failure = error.localizedDescription }
                }
            }
            .disabled(saving)
            if let failure {
                Text(failure).font(.callout).foregroundStyle(.red)
            } else if saving {
                ProgressView("Saving to Notes…")
            } else if heightClass != .compact && !textSize.isAccessibilitySize {
                Text(UIDevice.current.userInterfaceIdiom == .pad
                     ? "Pinch to zoom. Pan with two fingers. Squeeze and hold to erase with Apple Pencil Pro."
                     : "Pinch to zoom. Move the page with two fingers.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(14).background(Theme.paper).interactiveDismissDisabled()
    }
}

struct MobileSketchImage: View {
    @Environment(MobileWorkspace.self) private var workspace
    let sketch: Sketch

    var body: some View {
        SketchThumbnail(sketch: sketch) { value, dark in
            try await workspace.disk.preview(value, dark: dark)
        }
    }
}

struct SketchNote: View {
    @Environment(MobileWorkspace.self) private var workspace
    @Environment(ReadingPath.self) private var path
    let item: Saved
    let sketch: Sketch
    let history: Bool
    var select: (MathSelection?) -> Void

    var body: some View {
        Page(maxWidth: 940) {
            if history { Subtitle("Saved version · " + item.date.formatted()) }
            Text(mathLabel: item.title).font(.system(.title2, design: .serif)).accessibilityAddTraits(.isHeader)
            MobileSketchImage(sketch: sketch)
            HStack {
                if !history && !item.record.archived {
                    Button("Edit drawing", systemImage: "pencil.tip.crop.circle") { workspace.editDrawing(item) }
                        .buttonStyle(.bordered)
                }
                Button("Ask about this", systemImage: "bubble.left") { path.excerpt = ReadingExcerpt(item, text: item.record.text.nonempty ?? item.title) }
            }
            if let note = item.record.content.note {
                let parts = note.blocks.filter { $0.text.nonempty != nil }.map { MathPart($0).linking($0.inlineLinks, in: workspace.state) }
                if !parts.isEmpty {
                    MathText(parts: parts, open: { path.follow($0, in: workspace.state) }, select: select)
                }
                ForEach(note.sources, id: \.self) { source in
                    NavigationLink(value: Destination.record(source.record, source)) {
                        Label(MathLabel.plain(source.sourceTitle ?? workspace.state.current[source.record]?.title ?? "Original question"), systemImage: "link")
                    }
                }
            }
        }
    }
}
