import SwiftUI

struct ReferencePane: View {
    @EnvironmentObject private var desk: Desk
    @AppStorage("note.font") private var size = TextSize.note
    let reading: ReferenceReading
    private var item: Saved { reading.item }
    private var ref: Reference { reading.ref }
    private var earlier: Bool { desk.state.current[item.id]?.revision != item.revision }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: item.kind.symbol).foregroundStyle(Color.jade)
                Text(mathLabel: item.caption(for: ref)).lineLimit(1).truncationMode(.middle).help(item.caption(for: ref))
                if earlier { Badge("Earlier version", .rust) }
                Spacer(minLength: 2)
                Glyph("Open in main pane", "arrow.up.left.and.arrow.down.right") {
                    desk.closeReference()
                    if earlier { desk.panel = .previous(item, ref) }
                    else { desk.visit(.item(item.id), anchor: ref) }
                }
                Glyph("Close reference", "xmark") { desk.closeReference() }.keyboardShortcut(.cancelAction)
            }.font(.callout.weight(.medium)).padding(.horizontal, 10).frame(height: 31).background(Theme.card)
            Divider()
            if let original = desk.state.readingPDF(for: item, at: ref), let library = desk.library {
                ReadOnlyPDF(library: library, digest: original, page: ref.page ?? 1, anchor: item.readingAnchor(ref))
            } else {
                PaperScroll(maxWidth: 700) {
                    Text(mathLabel: item.title).serif(21).textSelection(.enabled)
                    content
                }
            }
        }.accessibilityElement(children: .contain).accessibilityLabel("Reference")
    }

    @ViewBuilder private var content: some View {
        switch item.record.content {
        case .conversation(let chat):
            let turns = ref.block == nil ? chat.turns : chat.turns.filter { $0.id == ref.block }
            ForEach(turns) { turn in
                if let sketch = turn.sketch { SketchLink(reference: sketch) }
                MathPaper(turn.question, size: size).tableSurface()
                MathPaper(turn.reviewedAnswer, size: size, reading: true, lesson: true, links: turn.inlineLinks)
                Divider()
            }
        case .note(let note):
            if let sketch = note.sketch { SketchImage(sketch: sketch) }
            MathPaper(sections: note.blocks.map(PaperSection.init), size: size, current: ref.block)
        case .source(let source):
            if let library = desk.library {
                PlainSource(library: library, source: source, ref: ref, size: size)
            }
        case .project(let project):
            let lines = project.files[ref.file ?? project.root]?.text?.components(separatedBy: "\n") ?? []
            let first = max(0, (ref.line ?? 1) - 1)
            Text(verbatim: lines.dropFirst(first).joined(separator: "\n")).font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
        case .exercise(let exercise):
            MathPaper(exercise.prompt, size: size, reading: true)
            if let attempt = exercise.attempts.first(where: { $0.id == ref.block }) {
                MathPaper(attempt.summary, size: size, reading: true)
            }
        default:
            MathPaper(item.record.text, size: size, reading: true)
        }
    }
}

private struct PlainSource: View {
    let library: Library
    let source: Source
    let ref: Reference
    let size: CGFloat
    @State private var text: String?
    var body: some View {
        Group {
            if let text {
                if source.isReadingText { MathPaper(text, size: size, reading: true) }
                else { Text(verbatim: text).font(.system(size: size, design: .serif)).textSelection(.enabled) }
            } else { ProgressView() }
        }.task {
            do {
                let body = try await Task.detached { try library.text(from: source, page: ref.page ?? 1) }.value
                if let quote = ref.quote.nonempty, let start = body.range(of: quote)?.lowerBound {
                    text = String(body[start...])
                } else { text = body }
            } catch { text = error.localizedDescription }
        }
    }
}

struct ReferenceImage: View {
    let image: NSImage
    let text: String

    var body: some View {
        let width = min(464, image.size.width * 0.58)
        let height = width * image.size.height / max(1, image.size.width)
        ScrollView {
            Image(nsImage: image).resizable().scaledToFit().frame(width: width)
                .accessibilityLabel(text)
        }.scrollBounceBehavior(.basedOnSize).frame(width: width, height: min(288, ceil(height)))
    }
}

struct ReferenceCard: View {
    let ref: Reference
    let library: Library
    let label: String
    let earlier: Bool
    var paragraph = ""
    var open: (() -> Void)?
    @EnvironmentObject private var desk: Desk
    @State private var compare = false
    @State private var preview: ReferencePreview?
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let presentation = preview?.presentation(in: paragraph) ?? .excerpt
            let compact = presentation != .excerpt && !compare
            HStack {
                let heading = presentation == .quoted ? "Quoted from" : "Source"
                Label(earlier ? "Earlier version" : compact ? heading : "Source preview", systemImage: "text.quote")
                    .font(.callout.weight(.medium)).foregroundStyle(earlier ? Color.rust : .jade)
                Spacer()
                if presentation != .excerpt, let open {
                    let same = desk.selected?.id == ref.record
                    Button(same ? "Go to source" : "Open beside", systemImage: same ? "arrow.right" : "rectangle.split.2x1", action: open)
                        .buttonStyle(.plain).foregroundStyle(Color.jade).reviewControl("open-quote")
                } else {
                    Text(ref.locator).font(.caption).foregroundStyle(.secondary)
                }
            }
            if compact, let preview {
                Text(mathLabel: preview.source).font(.body.weight(.medium)).lineLimit(4)
                if presentation == .quoted {
                    Button("Compare original", systemImage: "doc.text.magnifyingglass") { compare = true }
                        .buttonStyle(.plain).foregroundStyle(Color.jade).reviewControl("compare-quote")
                }
            } else if let preview {
                if let bytes = preview.image, let image = NSImage(data: bytes) {
                    ReferenceImage(image: image, text: preview.text)
                } else if !preview.text.isEmpty {
                    ScrollView {
                        if preview.typeset {
                            MathPaper(preview.text, size: 15, reading: true)
                        } else {
                            Text(verbatim: preview.text).font(.system(size: 15, design: .serif)).lineSpacing(4)
                                .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                        }
                    }.scrollBounceBehavior(.basedOnSize).frame(maxHeight: 265).fixedSize(horizontal: false, vertical: true)
                }
                if preview.continues { Text("Open the reference to keep reading.").font(.caption) }
            } else if let failure { Text(failure).foregroundStyle(.secondary) }
            else { ProgressView().controlSize(.small) }
            if !compact {
                Divider()
                Text(preview?.source ?? label).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
        }.padding(15).frame(width: 494, alignment: .leading)
            .task(id: ref) {
                preview = nil
                failure = nil
                do {
                    let result = try await Task.detached(priority: .userInitiated) {
                        try ReferencePreview.load(ref, in: library)
                    }.value
                    guard !Task.isCancelled else { return }
                    preview = result
                } catch { if !Task.isCancelled { failure = error.localizedDescription } }
            }
    }
}
