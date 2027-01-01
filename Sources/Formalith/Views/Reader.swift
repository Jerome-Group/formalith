import SwiftUI
import PDFKit

struct ReaderPage: View {
    @EnvironmentObject var desk: Desk
    let item: Saved
    @Binding var source: Source
    @Environment(\.documentSize) private var space
    @StateObject private var reader = ReaderController()
    @AppStorage("reader.fit") private var readingFit = ReadingFit.automatic
    @State private var loadedText: String?
    @State private var find = false
    @State private var transcript: PageText?
    @State private var query = ""
    @State private var outline = false
    @State private var showMarks = true
    @State private var showSettled = false
    @State private var addingUnit = false
    @State private var name = ""
    @State private var first = 1
    @State private var last = 1
    @FocusState private var searching: Bool
    private var positionKey: String { desk.viewKey("page." + item.id.uuidString, goalID: desk.goal) }
    private var bookmarkKey: String { positionKey + ".passage" }
    private var unit: SourceUnit? { source.uniqueUnit(on: reader.page, preferred: desk.location.anchor?.unit) }
    private var marks: [Reference] {
        guard showMarks else { return [] }
        return desk.state.records(.annotation).compactMap { saved in
            guard let mark = saved.record.content.annotation, showSettled || mark.settled != true, mark.passage.record == item.id,
                  mark.passage.sourceDigest == source.original || source.link(for: mark.passage)?.matched == true,
                  let location = desk.state.readingLocation(mark.passage) else { return nil }
            if let focus = reader.focusedPassage, location.page == focus.page, location.region == focus.region { return nil }
            return location
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if source.isPDF && source.original != nil {
                tools
                if find { findBar }
                Divider()
                HStack(spacing: 0) {
                    if outline { unitList.frame(width: 175); Divider() }
                    ZStack(alignment: .top) {
                        PDFSurface(reader: reader, passageAction: act)
                            .onChange(of: readingFit) { _, mode in reader.choose(mode) }
                            .onChange(of: marks, initial: true) { _, values in reader.updateMarks(values) }
                        if reader.document == nil && reader.error == nil { ProgressView().padding() }
                        if let error = reader.error {
                            HStack { Text(error); Glyph("Dismiss", "xmark") { reader.error = nil } }.tableSurface().padding()
                        }
                    }
                }
                if reader.selection != nil {
                    Divider()
                    selectionBar
                } else if let ref = reader.focusedPassage {
                    Divider()
                    HStack {
                        Label("Cited region · p. \(ref.page ?? reader.page)", systemImage: "viewfinder").foregroundStyle(Color.jade)
                        Spacer()
                        Button("Reveal") { reader.show(item.readingAnchor(ref)) }
                        Glyph("Clear highlight", "xmark") { reader.clearHighlight() }
                    }.font(.callout).padding(.horizontal, 10).frame(height: 34).background(Color.chalk)
                }
            } else if let loadedText {
                PaperScroll {
                    Text(mathLabel: item.title).serif(26)
                    MathPaper(loadedText, size: 15, reading: true) { _, quote, action in
                        reader.selection = quote.isEmpty ? nil : PageSelection(page: 1, quote: quote)
                        if let action { act(action) }
                    }
                }
                if reader.selection != nil { selectionBar }
            } else { sourceOverview }
        }
        .sheet(item: $transcript) { target in
            TranscriptionPanel(target: target).modifier(SheetDismissal(.editing))
        }
        .task(id: source.original) { await load() }
        .onReceive(desk.focusSource) { ref in if ref.record == item.id { reader.show(item.readingAnchor(ref)) } }
        .onChange(of: desk.location.anchor) { _, ref in if let ref, ref.record == item.id { reader.show(item.readingAnchor(ref)) } }
        .onChange(of: reader.focusedPassage) { _, ref in
            guard var bookmark = ref else { UserDefaults.standard.removeObject(forKey: bookmarkKey); return }
            bookmark.quote = ""
            bookmark.sourceTitle = nil
            if let data = try? Codec.encode(bookmark) { UserDefaults.standard.set(data, forKey: bookmarkKey) }
        }
        .onChange(of: reader.page) { _, page in
            UserDefaults.standard.set(page, forKey: positionKey)
            desk.readingPages[item.id] = page
        }
    }

    private var tools: some View {
        let practice = ReadingExercises(desk.state).at(item.reference(page: reader.page, unit: unit?.id))
        return HStack(spacing: 2) {
            Glyph("Outline", "list.bullet", active: outline) { outline.toggle() }
            PDFControls(reader: reader)
            if let printed = source.printedPages?[String(reader.page)] {
                Text("Printed \(printed)").font(.caption).foregroundStyle(.secondary).help("Printed page")
            }
            Divider().frame(height: 16).padding(.horizontal, 3)
            if space.width < 485 {
                Menu {
                    ForEach(ReaderTool.allCases, id: \.self) { mode in
                        Button(mode.rawValue, systemImage: mode.symbol) { change(mode) }
                    }
                } label: { MenuGlyph("Selection tool", reader.tool.symbol) }
                    .fixedSize().menuStyle(.borderlessButton).help("Selection tool").accessibilityLabel("Selection tool")
            } else {
                ForEach(ReaderTool.allCases, id: \.self) { mode in
                    Glyph(mode.rawValue, mode.symbol, active: reader.tool == mode) { change(mode) }
                }
            }
            Spacer(minLength: 0)
            if space.width >= 550, reader.canGoBack {
                Glyph("Back in PDF", "arrow.uturn.backward", action: reader.back)
            }
            if source.transcription(reader.page) != nil && space.width >= 550 {
                Glyph("Read transcription", "text.viewfinder", active: true) { openText() }
            }
            if space.width >= 560, let first = practice.first {
                if practice.count == 1 {
                    Glyph("Practice this page", "checklist") { desk.visit(.item(first.id)) }
                        .accessibilityHint(first.title)
                } else {
                    Menu { practiceChoices(practice) } label: { MenuGlyph("Practice this page", "checklist") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                }
            }
            Glyph("Find text", "magnifyingglass", active: find) { find.toggle(); searching = find }.keyboardShortcut("f")
            Menu {
                PDFHistoryActions(history: reader)
                Divider()
                Button("Ask about this page") { capturePage(ask: true) }
                Button("Ask with page image") { capturePage(ask: true, image: true) }
                if reader.page > 0, reader.page < source.pages {
                    Menu("Study a page range") {
                        let page = reader.page
                        let count = min(ReadingRange.maximum, source.pages - page + 1)
                        ForEach(2...ReadingRange.maximum, id: \.self) { length in
                            if length <= count, let range = ReadingRange(item.reference(page: page), through: page + length - 1) {
                                Button(range.label) { desk.attempt { try desk.prepareReading(range) } }
                            }
                        }
                    }
                }
                if space.width < 560, !practice.isEmpty {
                    Menu("Practice this page") { practiceChoices(practice) }
                }
                Button("Copy page reference") { capturePage() }
                Button("Other readings of this page…") { investigate(item.reference(page: reader.page)) }
                if let unit { Button("Other readings of this unit…") { investigate(item.reference(page: unit.first, unit: unit.id)) } }
                Button(source.transcription(reader.page) == nil ? "Transcribe page…" : "Review transcription…") { openText() }
                if reader.page < source.pages {
                    Button("Recognize missing text…") { openText(batch: true) }
                }
                Button("Add a unit…") { showUnitEditor() }
                if desk.goal != nil {
                    Button("Add page to reading path") { addStep(page: reader.page) }
                    if let unit { Button("Add “\(unit.title)” to path") { addStep(page: unit.first, unit: unit) } }
                }
                Divider()
                Toggle("Continuous scroll", isOn: $reader.continuous)
                Toggle("Show annotations", isOn: $showMarks)
                Toggle("Include settled annotations", isOn: $showSettled).disabled(!showMarks)
                Button("Source details") { desk.inspector = .details; desk.inspect = true }
            } label: { MenuGlyph("Page actions", "ellipsis.circle").frame(width: 22) }
                .fixedSize().menuStyle(.borderlessButton).menuIndicator(.hidden)
                .accessibilityLabel("Page actions").help("Page actions")
                .popover(isPresented: $addingUnit) { unitEditor }
        }.padding(.horizontal, 8).frame(height: 38).background(Color.margin.opacity(0.65))
    }

    private func change(_ mode: ReaderTool) {
        reader.view?.clearSelection()
        reader.clearHighlight()
        reader.selection = nil
        reader.tool = mode
    }

    private var selectionBar: some View {
        HStack(spacing: 8) {
            if let pick = reader.selection {
                if let image = pick.image, let preview = NSImage(data: image) {
                    Image(nsImage: preview).resizable().scaledToFit().frame(maxWidth: 82, maxHeight: 45)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(source.pageLabel(pick.page) + (pick.image == nil ? "" : " · Region")).subhead()
                    Text(pick.quote.nonempty ?? "Image selection").font(.callout).lineLimit(2)
                }
            }
            Spacer()
            Button("Ask") { act(.ask) }.keyboardShortcut("j", modifiers: [.command, .shift])
            PassageActions(perform: act) {
                reader.selection = nil
                reader.clearHighlight()
                reader.view?.clearSelection()
                reader.tool = .text
            }
        }.padding(.horizontal, 10).padding(.vertical, 9).background(Color.chalk)
    }

    private func practiceChoices(_ items: [Saved]) -> some View {
        ForEach(items) { exercise in
            Button(MathLabel.plain(exercise.title)) { desk.visit(.item(exercise.id)) }
        }
    }

    private var findBar: some View {
        HStack {
            TextField("Find text in PDF", text: $query).focused($searching).textFieldStyle(.roundedBorder).onSubmit { reader.find(query) }
            Text(reader.searchStatus).font(.caption).foregroundStyle(.secondary)
            Glyph("Previous", "chevron.up") { reader.find(query, backwards: true) }
            Glyph("Next", "chevron.down") { reader.find(query) }
            Glyph("Close search", "xmark") { find = false }.keyboardShortcut(.cancelAction)
        }.padding(.horizontal, 10).padding(.bottom, 7)
    }

    private var unitList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    SectionTitle("Units")
                    Spacer()
                    Glyph("Add unit", "plus") { showUnitEditor() }
                }
                if source.units.isEmpty { Text("Define page ranges for chapters, sections or lectures.").font(.caption).foregroundStyle(.secondary) }
                ForEach(source.units) { value in
                    Button { desk.follow(item.reference(page: value.first, unit: value.id)) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(mathLabel: value.title).fontWeight(.medium).multilineTextAlignment(.leading)
                            Text(value.label).font(.caption).foregroundStyle(.secondary)
                        }.padding(7).frame(maxWidth: .infinity, alignment: .leading)
                            .background(unit?.id == value.id ? Color.chalk : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).contextMenu {
                        Button("Other readings…") { investigate(item.reference(page: value.first, unit: value.id)) }
                        Button("Attach unit") { desk.askAbout(item.reference(page: value.first, unit: value.id)) }
                        if desk.goal != nil { Button("Add to reading path") { addStep(page: value.first, unit: value) } }
                        Button("Remove unit") { source.units.removeAll { $0.id == value.id } }
                    }
                }
            }.padding(12)
        }.background(Color.margin)
    }

    private var unitEditor: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("New source unit").fontWeight(.semibold)
            TextField("Chapter, section or lecture", text: $name).field()
            HStack {
                Text("Pages")
                TextField("Start", value: $first, format: .number.grouping(.never)).frame(width: 56)
                Text("to")
                TextField("End", value: $last, format: .number.grouping(.never)).frame(width: 56)
            }
            HStack {
                Button("Cancel") { addingUnit = false }
                Spacer()
                Button("Add") {
                    source.units.append(SourceUnit(title: name.trimmed, first: first, last: last))
                    source.units.sort { $0.first == $1.first ? $0.last > $1.last : $0.first < $1.first }
                    addingUnit = false
                    outline = true
                }.disabled(name.trimmed.isEmpty || first < 1 || last < first || last > source.pages)
            }
        }.padding(15).frame(width: 275)
    }

    private var sourceOverview: some View {
        PaperScroll {
            Badge(source.access)
            Text(mathLabel: item.title).serif(26)
            Text(source.citation).foregroundStyle(.secondary)
            if !source.abstract.isEmpty { MathPaper(source.abstract, size: 14, reading: true) }
            if let url = URL(string: source.url), url.scheme == "https" { Link("Visit source ↗", destination: url) }
            Text("Reuse licence · " + (source.licence.nonempty ?? "Unknown")).font(.callout)
            Button("Edit metadata or attach a copy") { desk.inspect = true; desk.inspector = .details }
            if source.original != nil { Button("Export original") { desk.panel = .export(item) } }
        }
    }

    private func showUnitEditor() {
        name = ""
        first = reader.page
        last = reader.page
        addingUnit = true
    }

    private func investigate(_ ref: Reference) {
        desk.attempt {
            try desk.flush()
            let saved = try desk.store().get(item.id)
            desk.panel = .readingHistory(saved.reference(page: ref.page, unit: ref.unit))
        }
    }

    private func addStep(page: Int, unit: SourceUnit? = nil) {
        desk.attempt {
            try desk.flush()
            guard let target = desk.goal else { throw Problem.message("Select a work goal first.") }
            let saved = try desk.store().get(item.id)
            let step = Milestone(title: unit?.title ?? "\(saved.title) · p. \(page)", source: saved.reference(page: page, unit: unit?.id))
            desk.mutate(target) { $0.content.goal?.path.append(step) }
            desk.tell("Added to \(desk.state.name(target))")
        }
    }

    private func act(_ intent: PassageAction) {
        useSelection { desk.perform(intent, on: $0) }
    }

    private func useSelection(_ action: (Reference) -> Void) {
        desk.attempt {
            guard let value = reader.selection else { return }
            try desk.flush()
            let lib = try desk.store()
            let saved = try lib.get(item.id)
            guard saved.record.content.source?.original == source.original else { throw Problem.message("The document changed. Select the passage again.") }
            var region = value.region
            if let bytes = value.image { region?.snapshot = try lib.vault.put(bytes) }
            let unit = saved.record.content.source?.passageUnit(on: value.page, quote: value.quote,
                                                                text: reader.document?.page(at: value.page - 1)?.string)
            let ref = saved.reference(page: value.page, unit: unit, quote: value.quote, region: region)
            action(ref)
        }
    }

    private func openText(batch: Bool = false) {
        desk.attempt {
            try desk.flush()
            let saved = try desk.store().get(item.id)
            guard saved.record.content.source?.original == source.original else {
                throw Problem.message("Reopen this page in the updated document.")
            }
            transcript = PageText(item: saved, page: reader.page, batch: batch)
        }
    }

    private func capturePage(ask: Bool = false, image: Bool = false) {
        desk.attempt {
            try desk.flush()
            let saved = try desk.store().get(item.id)
            guard saved.revision == desk.state.current[item.id]?.revision,
                  saved.record.content.source?.original == source.original,
                  reader.page > 0, reader.page <= source.pages else {
                throw Problem.message("Reopen the page before attaching it.")
            }
            let unit = source.uniqueUnit(on: reader.page)?.id
            let clip: Reference
            if image {
                clip = try desk.store().pageImages(saved.reference(page: reader.page, unit: unit)).first
            } else {
                let text = source.transcription(reader.page)?.passage ?? reader.document?.page(at: reader.page - 1)?.string?.pdfReadingText ?? ""
                clip = saved.reference(page: reader.page, unit: unit, quote: text.clipped(9000))
            }
            desk.clip = clip
            if ask { desk.askAbout(clip) }
            else { desk.tell("Page available in notes and links") }
        }
    }

    private func load() async {
        reader.document = nil
        loadedText = nil
        guard let asset = source.original, let lib = desk.library else { return }
        do {
            let data = try await Task.detached { try lib.vault.data(asset) }.value
            try Task.checkCancellation()
            if source.isPDF {
                let start = UserDefaults.standard.integer(forKey: positionKey)
                let stored = UserDefaults.standard.data(forKey: bookmarkKey)
                    .flatMap { try? Codec.decode(Reference.self, $0) }
                    .flatMap { $0.record == item.id && $0.page == start ? item.readingLocation(for: $0) : nil }
                let anchor = desk.location.anchor.flatMap { item.readingLocation(for: $0) } ?? stored
                desk.readingPages[item.id] = anchor?.page ?? max(1, start)
                var viewport: ReadingViewport?
                if desk.location.screen == .item(item.id) {
                    if desk.location.anchor?.sourceDigest == asset, desk.returningViewport?.page == anchor?.page {
                        viewport = desk.returningViewport
                    }
                    desk.returningViewport = nil
                    desk.readingViewport = { [weak reader, id = item.id] ref in
                        guard ref.record == id, ref.sourceDigest == asset, ref.page == reader?.page else { return nil }
                        return reader?.viewport
                    }
                }
                if viewport == nil { reader.choose(readingFit) }
                reader.load(data, page: start, anchor: anchor.map(item.readingAnchor), viewport: viewport)
                reader.updateMarks(marks)
            } else if source.isReadingText {
                loadedText = Catalog.decodeText(data)
            }
        } catch { if !Task.isCancelled { reader.error = error.localizedDescription } }
    }
}

struct PDFControls: View {
    @ObservedObject var reader: ReaderController
    @State private var pageInput = ""
    @FocusState private var enteringPage: Bool

    var body: some View {
        HStack(spacing: 2) {
            Glyph("Previous page", "chevron.up") { reader.go(reader.page - 1) }.disabled(reader.page <= 1)
            TextField("Page", text: $pageInput)
                .frame(width: 40).multilineTextAlignment(.center)
                .focused($enteringPage)
                .onChange(of: reader.page, initial: true) { _, number in pageInput = String(number) }
                .onChange(of: enteringPage) { _, active in if !active { pageInput = String(reader.page) } }
                .onSubmit {
                    if let number = Int(pageInput.trimmed) { reader.go(number) }
                    pageInput = String(reader.page)
                }
            Text("/ \(reader.document?.pageCount ?? 0)").monospacedDigit().font(.caption).foregroundStyle(.secondary)
            Glyph("Next page", "chevron.down") { reader.go(reader.page + 1) }.disabled(reader.page >= (reader.document?.pageCount ?? 0))
            Glyph("Zoom out", "minus") { reader.changeZoom(increase: false) }
            Menu {
                ForEach(ReadingFit.allCases, id: \.self) { mode in
                    Button { reader.choose(mode) } label: {
                        if reader.fit == mode { Label(mode.rawValue, systemImage: "checkmark") }
                        else { Text(mode.rawValue) }
                    }
                }
                Divider()
                PDFPaperPicker()
            } label: { Text("\(reader.zoom)%").font(.caption.monospacedDigit()) }
                .menuStyle(.borderlessButton).frame(width: 57)
                .help("Page layout · \(reader.fit?.rawValue ?? "Manual zoom")")
            Glyph("Zoom in", "plus") { reader.changeZoom(increase: true) }
        }
    }
}
