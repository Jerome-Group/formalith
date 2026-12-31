import PDFKit
import SwiftUI

struct ReadingPair<Content: View>: View {
    @Environment(ReadingPath.self) private var path
    @Environment(\.dynamicTypeSize) private var type
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { frame in
            let wide = frame.size.width >= 820 && !type.isAccessibilitySize
            HStack(spacing: 0) {
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
                if wide, let ref = path.comparison {
                    Divider()
                    ReadingCompanion(reference: ref)
                        .frame(width: min(740, frame.size.width * 0.47))
                        .id(ref)
                }
            }
            .onChange(of: wide, initial: true) { _, canCompare in
                path.setComparisonWidth(canCompare)
            }
        }
    }
}

private struct ReadingCompanion: View {
    @Environment(ReadingPath.self) private var path
    @Environment(MobileWorkspace.self) private var workspace
    let reference: Reference
    @State private var item: Saved?
    @State private var preview: ReferencePreview?
    @State private var document: PDFDocument?
    @State private var control = ReaderControl()
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(mathLabel: item?.title ?? "Cited passage").font(.headline).lineLimit(2)
                    if let item {
                        let version = workspace.state.current[item.id]?.revision == item.revision ? nil : "Earlier version"
                        let page = document == nil ? reference.locator.nonempty : item.record.content.source?.units.first { $0.id == reference.unit }?.title
                        if let label = [version, page].compactMap({ $0 }).joined(separator: " · ").nonempty {
                            Subtitle(label)
                        }
                    }
                }
                Spacer()
                if control.canGoBack {
                    Button("Back to previous position", systemImage: "arrow.uturn.backward") { control.back() }
                        .frame(minWidth: 44, minHeight: 44)
                }
                Button("Open in full", systemImage: "arrow.up.left.and.arrow.down.right") {
                    path.openFull(reference)
                }.frame(minWidth: 44, minHeight: 44)
                Button("Close reference", systemImage: "xmark") { path.comparison = nil }
                    .frame(minWidth: 44, minHeight: 44).keyboardShortcut(.cancelAction)
            }
            .labelStyle(.iconOnly).padding(.horizontal, 14).padding(.vertical, 6)
            Divider()
            if let document, let item {
                PDFPane(document: document, control: control, anchor: item.readingAnchor(reference), placeKey: nil, continuous: false)
                    .modifier(PDFPaperStyle())
                Divider()
                HStack(spacing: 16) {
                    Button("Previous page", systemImage: "chevron.backward") { control.step(-1) }
                        .disabled(control.page == 1).frame(width: 44, height: 44)
                    Text("\(control.page) / \(document.pageCount)").monospacedDigit().font(.subheadline)
                        .accessibilityLabel("Page \(control.page) of \(document.pageCount)")
                    Button("Next page", systemImage: "chevron.forward") { control.step(1) }
                        .disabled(control.page == document.pageCount).frame(width: 44, height: 44)
                    if let page = reference.page, page != control.page {
                        Button("Cited page", systemImage: "bookmark") { control.jump(page) }.labelStyle(.titleAndIcon)
                    }
                }
                .labelStyle(.iconOnly)
            } else if let failure {
                ContentUnavailableView("Couldn’t show this passage", systemImage: "doc.questionmark", description: Text(failure))
            } else if let preview {
                Page {
                    if let sketch = item?.record.content.note?.sketch {
                        MobileSketchImage(sketch: sketch)
                    }
                    if preview.typeset {
                        MathText(preview.text)
                    } else {
                        Text(preview.text).font(reference.file == nil ? .body : .body.monospaced())
                            .textSelection(.enabled)
                    }
                    if preview.continues {
                        Button("Continue reading", systemImage: "arrow.right") { path.openFull(reference) }
                            .primaryActionStyle()
                    }
                }
            } else {
                ProgressView("Opening passage").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Theme.card)
        .task {
            do {
                let saved = try await workspace.disk.exact(reference)
                guard saved.contains(reference) else { throw Problem.message("This location is missing from its saved version.") }
                item = saved
                if let digest = workspace.state.readingPDF(for: saved, at: reference) {
                    let data = try await workspace.disk.data(digest)
                    guard let pdf = PDFDocument(data: data), pdf.pageCount > 0 else { throw Problem.message("Unable to read this PDF.") }
                    let page = reference.page ?? 1
                    guard (1...pdf.pageCount).contains(page) else { throw Problem.message("The cited page isn’t in this copy.") }
                    control.start = PDFPosition(page: page, unit: reference.unit)
                    control.page = control.start.page
                    document = pdf
                } else {
                    preview = try await workspace.disk.preview(reference)
                }
            } catch { failure = error.localizedDescription }
        }
    }
}
