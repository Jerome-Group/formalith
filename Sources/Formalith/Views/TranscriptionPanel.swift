import SwiftUI

struct TranscriptionPanel: View {
    @EnvironmentObject var desk: Desk
    @Environment(\.dismiss) private var dismiss
    let target: PageText
    @State private var text = ""
    @State private var recognized: String?
    @State private var image: Data?
    @State private var pending = false
    @State private var issue = ""
    @State private var zoom = 1.0
    @State private var through = 1

    var body: some View {
        if target.batch {
            VStack(alignment: .leading, spacing: 15) {
                SheetTop("Recognize missing text")
                let end = min(target.page + 23, target.item.record.content.source?.pages ?? target.page)
                Stepper("Pages \(target.page)–\(through)", value: $through, in: (target.page + 1)...max(target.page + 1, end))
                Text("Read up to 24 pages on this Mac. Pages with existing text stay as they are. Search and chat identify machine readings as OCR. Check formulae against the page.")
                HStack {
                    Spacer()
                    Button("Recognize pages") { batch() }.buttonStyle(.borderedProminent)
                }
            }.sheetSurface().onAppear { through = min(target.page + 23, target.item.record.content.source?.pages ?? target.page) }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                SheetTop("Transcription · Page \(target.page)")
                HStack {
                    Text(mathLabel: target.item.title).lineLimit(1).foregroundStyle(.secondary)
                    Spacer()
                    Slider(value: $zoom, in: 1...3).frame(width: 110).accessibilityLabel("Page magnification")
                    Button("Recognize again") { if let image { Task { await recognize(image) } } }
                        .disabled(pending || image == nil)
                }
                HSplitView {
                    GeometryReader { frame in
                        ScrollView([.horizontal, .vertical]) {
                            if let image, let page = NSImage(data: image) {
                                Image(nsImage: page).resizable().scaledToFit().frame(width: frame.size.width * zoom)
                            }
                        }
                    }.frame(minWidth: 250)
                    TextEditor(text: $text).font(.system(size: 14, design: .serif)).lineSpacing(4)
                        .accessibilityLabel("Page transcription").disabled(pending).frame(minWidth: 280)
                }.frame(height: min(645, max(275, desk.viewport.height - 260)))
                if !issue.isEmpty { Text(issue).foregroundStyle(Color.rust).lineLimit(2) }
                Text("Check symbols against the scan. Search and page questions use this text. The PDF stays unchanged.")
                    .font(.callout).foregroundStyle(.secondary)
                HStack {
                    if target.existing != nil {
                        Button("Remove transcription") { save(nil) }.disabled(pending)
                    }
                    Spacer()
                    if pending { ProgressView().controlSize(.small) }
                    if let recognized, text != recognized { Button("Revert to OCR") { text = recognized }.disabled(pending) }
                    Button("Save page text") { save(text) }
                        .buttonStyle(.borderedProminent).disabled(text.trimmed.isEmpty || pending)
                }
            }.sheetSurface(min(1040, max(640, desk.viewport.width - 70))).task { await load() }
        }
    }

    private func load() async {
        recognized = target.existing?.recognized
        text = target.existing?.text ?? ""
        pending = true
        defer { pending = false }
        do {
            let bytes = try await target.preview(in: desk.store())
            image = bytes
            if target.existing == nil { await recognize(bytes) }
        } catch { issue = error.localizedDescription }
    }

    private func recognize(_ bytes: Data) async {
        pending = true
        defer { pending = false }
        do {
            let read = try await Task.detached(priority: .userInitiated) { try PageOCR.recognize(bytes) }.value
            if read.trimmed.isEmpty { issue = "No text found. You can enter a transcription by hand."; return }
            issue = ""
            recognized = read
            text = read
        } catch { issue = error.localizedDescription }
    }

    private func save(_ value: String?) {
        do {
            try desk.flush()
            let update = try target.editing(recognized: recognized, text: value)
            let author = value == recognized && value != nil ? "Vision OCR" : "You"
            desk.accept(try desk.store().save(update, base: target.item.revision, author: author))
            dismiss()
        } catch { issue = error.localizedDescription }
    }

    private func batch() {
        let end = through
        desk.perform("Recognize pages \(target.page)–\(end)", record: target.item.id) { library in
            let record = try await target.fillingMissing(in: library, through: end)
            try Task.checkCancellation()
            try desk.flush()
            desk.accept(try library.save(record, base: target.item.revision, author: "Vision OCR"))
            desk.tell("Page text saved. Review OCR from the page menu.")
        }
        dismiss()
    }
}
