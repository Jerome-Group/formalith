import SwiftUI

struct SourceDetails: View {
    @EnvironmentObject var desk: Desk
    let item: Saved
    @Binding var source: Source
    @State private var evidence = false
    @State private var substitute = false
    @State private var alternative: UUID?
    @State private var page = 1
    @State private var reason = ""

    var body: some View {
        Group {
            Picker("Material", selection: $source.type) {
                ForEach(Source.Kind.allCases, id: \.self) { Text($0.rawValue) }
            }
            HStack {
                Badge(source.access)
                Badge(source.origin.rawValue, .lake)
                Spacer()
                if source.pages > 0 { Text("\(source.pages) pages").font(.caption).foregroundStyle(.secondary) }
            }
            if source.openPDF != nil && source.original == nil {
                Button("Download available PDF") { update(download: true) }
            }
            Button(source.original == nil ? "Attach a copy…" : "Attach new edition…") { attach() }
            LabeledText("Authors", $source.authors)
            HStack { LabeledText("Year", $source.year); LabeledText("Edition", $source.edition) }
            LabeledText("Journal or publisher", $source.publisher)
            LabeledText("DOI", $source.doi)
            if !source.doi.isEmpty { Button("Fill missing metadata from DOI") { update(download: false) }.buttonStyle(.link) }
            LabeledText("URL", $source.url)
            LabeledText("Citation key", $source.citationKey, source.key(for: item.record))
            LabeledText("Reuse licence", $source.licence, "Unknown")
            if source.rights == .openAccess { Text("Open for reading. Check the reuse licence before redistributing.").font(.caption) }
            DisclosureGroup("Abstract and provenance", isExpanded: $evidence) {
                VStack(alignment: .leading, spacing: 9) {
                    LabeledText("Abstract", $source.abstract, lines: 3)
                    LabeledText("Provenance", $source.provenance)
                    LabeledText("Metadata confidence", $source.confidence)
                    if let hash = source.original {
                        Text(hash).textSelection(.enabled).font(.caption2.monospaced())
                    }
                    ForEach(Array((source.catalogEvidence ?? []).enumerated()), id: \.offset) { _, item in
                        Text("\(item.basis.rawValue.capitalized) · \(item.fields.joined(separator: ", "))").font(.caption).fontWeight(.medium)
                        Text(item.locator).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Text("Export naming rule v\(source.ruleVersion)").font(.caption)
                }.padding(.top, 7)
            }
            DisclosureGroup("Passage corrections", isExpanded: $substitute) {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(source.substitutions) { value in
                        ReferenceButton(ref: value.original)
                        ReferenceButton(ref: value.alternative)
                        Text(value.reason).font(.callout)
                    }
                    if let clip = desk.clip, clip.record == item.id {
                        Text("For \(clip.locator)").subhead()
                        RecordPicker(label: "Prefer", entries: desk.state.records(.source).filter { $0.id != item.id }, selection: $alternative)
                        TextField("Page", value: $page, format: .number.grouping(.never))
                        LabeledText("Why this passage?", $reason)
                        Button("Record substitution") {
                            guard let alternative, let other = desk.state.current[alternative], let material = other.record.content.source,
                                  page > 0, page <= material.pages else {
                                desk.report(Problem.message("Choose an available page in another source."))
                                return
                            }
                            source.substitutions.append(Substitution(original: clip, alternative: other.reference(page: page), reason: reason))
                            reason = ""
                        }.disabled(reason.trimmed.isEmpty || alternative == nil)
                    } else { Text("Select a passage in this document first.").font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
    }

    private func update(download: Bool) {
        desk.perform(download ? "Download source" : "Look up DOI", record: item.id) { library in
            let existing = try library.get(item.id)
            let updated = try await download ? Catalog.downloadPDF(for: existing.record, into: library.vault) : Catalog.enrich(existing.record)
            try Task.checkCancellation()
            try desk.flush()
            let saved = try library.save(updated, base: existing.revision, author: download ? "Import" : "Metadata lookup")
            desk.accept(saved)
        }
    }

    private func attach() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.pdf, .plainText]
        picker.prompt = "Attach to source"
        guard picker.runModal() == .OK, let url = picker.url else { return }
        desk.perform("Attach source", record: item.id) { library in
            let existing = try library.get(item.id)
            let data = try await Task.detached { try Catalog.importFile(url, into: library.vault) }.value
            guard let value = data.first?.content.source, let digest = value.original, var next = existing.record.content.source else { return }
            next.filename = value.filename
            if digest != next.original { next.transcriptions = nil }
            next.original = digest
            next.pages = value.pages
            next.units = value.units
            next.catalogEvidence = (next.catalogEvidence ?? []) + (value.catalogEvidence ?? [])
            next.provenance = value.provenance
            next.origin = .supplied
            var updated = existing.record
            updated.content = .source(next)
            try desk.flush()
            let saved = try library.save(updated, base: existing.revision, author: "Attached copy")
            desk.accept(saved)
            desk.tell("Attached a new revision. Earlier passages still point to their original edition.")
        }
    }
}

struct MarginPanel: View {
    @EnvironmentObject var desk: Desk
    var ref: Reference
    @State private var text = ""
    @State private var question = false
    @State private var image: NSImage?
    @FocusState private var editing: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            SheetTop("In the margin")
            Text(desk.state.caption(ref)).fontWeight(.medium)
            if let image { Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 135) }
            if !ref.quote.isEmpty { Text(ref.quote).lineLimit(7).foregroundStyle(.secondary).textSelection(.enabled) }
            Picker("Type", selection: $question) {
                Text("Keep an idea").tag(false)
                Text("Question").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            TextField(question ? "What do you want to ask?" : "Write an observation or idea", text: $text, axis: .vertical)
                .lineLimit(4...9).field().focused($editing)
            HStack {
                if question {
                    Button("Discuss in main chat") { desk.askAbout(ref, text) }.disabled(text.trimmed.isEmpty)
                }
                Spacer()
                Button("Save annotation") {
                    desk.attempt {
                        let mark = Annotation(passage: ref, idea: question ? "" : text, question: question ? text : "")
                        let record = Record(title: text.clipped(82), content: .annotation(mark), goals: desk.goal.map { [$0] } ?? [])
                        try desk.add(record, navigate: false)
                        desk.panel = nil
                        desk.inspect = true
                        desk.inspector = .marks
                    }
                }.keyboardShortcut(.defaultAction).disabled(text.trimmed.isEmpty)
            }
        }.sheetSurface(555).onAppear {
            editing = true
            if let digest = ref.region?.snapshot, let data = try? desk.library?.vault.data(digest) { image = NSImage(data: data) }
        }
    }
}

struct AnnotationPage: View {
    @EnvironmentObject var desk: Desk
    var item: Saved
    @Binding var mark: Annotation
    var body: some View {
        PaperScroll {
            HStack {
                Badge("Annotation")
                ReferenceButton(ref: mark.passage)
                Spacer()
                Button(mark.settled == true ? "Reopen" : "Settle") { mark.settled = mark.settled != true }
                    .help("Settled annotations stay in history and search. Reopen to show in the active margin.")
            }
            if let digest = mark.passage.region?.snapshot, let data = try? desk.library?.vault.data(digest), let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 235)
            }
            if !mark.passage.quote.isEmpty { Text(mark.passage.quote).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) }
            if !mark.question.isEmpty {
                Text("Original question").subhead()
                MathPaper(mark.question, size: 15, reading: true)
            }
            if !mark.answer.isEmpty {
                Text("Saved answer · Agent").subhead()
                MathPaper(mark.answer, size: 14, reading: true)
            }
            LabeledText("Your note", $mark.idea, lines: 3)
            VStack(alignment: .leading, spacing: 8) {
                if let chat = mark.conversation, let turn = mark.turn, let conversation = desk.state.current[chat],
                   conversation.record.content.conversation?.turns.contains(where: { $0.id == turn }) == true {
                    Button("Open conversation at answer") { desk.visit(.item(chat), anchor: conversation.reference(block: turn)) }
                }
                if let saved = mark.reply { Button("As answered") { desk.follow(saved) } }
                Button("Discuss this annotation") {
                    desk.discussAnnotation(item)
                }
            }
        }
    }
}
