import PDFKit
import SwiftUI

struct PassageDraft: Identifiable {
    let id = UUID()
    var passage: Reference
    var snapshot: Data?
}

@MainActor @Observable
final class ReaderControl {
    weak var view: PDFView?
    var page = 1
    @ObservationIgnored weak var reader: ReadingScroll?
    @ObservationIgnored var readingPoint: CGPoint?
    var selection = false

    func jump(_ page: Int, to point: CGPoint? = nil) {
        readingPoint = point
        if let view, let document = view.document {
            guard let target = document.page(at: page - 1) else { return }
            view.go(to: target)
            if let point {
                let box = target.bounds(for: .cropBox)
                view.go(to: PDFDestination(page: target, at: CGPoint(x: box.minX, y: min(box.maxY, box.maxY - point.y + 24))))
            }
        } else {
            reader?.jump(page, to: point)
        }
        self.page = page
    }

    func step(_ change: Int) { jump(page + change) }

    func passage(from saved: Saved, unit: SourceUnit?) -> PassageDraft? {
        guard let view, let document = view.document, let selected = view.currentSelection,
              let page = selected.pages.first, let quote = selected.quote(on: page) else { return nil }
        let pageNumber = document.index(for: page) + 1
        let activeUnit = unit.flatMap { ($0.first...$0.last).contains(pageNumber) ? $0 : nil }
        let area = SelectionRegion.capture(page: page, crop: selected.bounds(for: page))
        let selection = saved.reference(page: pageNumber, unit: activeUnit?.id, quote: quote, region: area)
        return PassageDraft(passage: selection)
    }

    func region(from saved: Saved, location: CGRect, unit: SourceUnit?) -> PassageDraft? {
        guard let view, let document = view.document,
              let page = view.page(for: CGPoint(x: location.midX, y: location.midY), nearest: false) else { return nil }
        let bounds = page.bounds(for: .cropBox)
        let crop = view.convert(location, to: page).standardized.intersection(bounds)
        guard let area = SelectionRegion.capture(page: page, crop: crop),
              let snapshot = try? area.png(from: page) else { return nil }
        let pageNumber = document.index(for: page) + 1
        let activeUnit = unit.flatMap { ($0.first...$0.last).contains(pageNumber) ? $0 : nil }
        let quote = page.selection(for: crop)?.string ?? ""
        return PassageDraft(passage: saved.reference(page: pageNumber, unit: activeUnit?.id, quote: quote, region: area),
                            snapshot: snapshot)
    }
}

struct SourceReader: View {
    @Environment(ReadingPath.self) private var path
    @Environment(MobileWorkspace.self) private var workspace
    @Environment(\.horizontalSizeClass) private var sizeClass
    let saved: Saved
    let source: Source
    let digest: String
    let anchor: Reference?
    @State private var control = ReaderControl()
    @State private var pdf: PDFDocument?
    @State private var failure: String?
    @Environment(\.verticalSizeClass) private var vertical
    @State private var info = false
    @State private var printer: PaperPrinter?
    @State private var reading = false
    @State private var originalRect: CGRect?
    private var placeKey: String { "place." + digest }
    private var modeKey: String { "reading." + digest }
    @State private var choosingRegion = false
    @State private var selectionRect: CGRect?
    @State private var drafting: PassageDraft?
    @State private var activeUnit: SourceUnit?
    @State private var askingForPage = false
    @State private var pageInput = ""

    var body: some View {
        VStack(spacing: 0) {
            readingArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(reading ? Color(uiColor: .systemBackground) : Theme.paper)
            if pdf != nil { readerToolbar }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Ask on Mac", systemImage: "bubble.left") {
                    let selected = reading ? nil : control.passage(from: saved, unit: activeUnit)?.passage
                    let page = selected?.page ?? control.page
                    let excerpt = selected?.quote.nonempty ?? pdf?.page(at: page - 1)?.string ?? ""
                    path.excerpt = ReadingExcerpt(saved, text: excerpt, page: source.pageLabel(page))
                }
                .disabled(pdf == nil)
            }
        }
        .onDisappear {
            let point = control.readingPoint
            let bookmark = point.map { [CGFloat(control.page), $0.x, $0.y] }
            UserDefaults.standard.set(bookmark, forKey: placeKey + ".line")
        }
        .onChange(of: control.page) { _, number in
            if (1...max(1, source.pages)).contains(number) {
                UserDefaults.standard.set(number, forKey: placeKey)
            }
        }
        .task(id: digest) {
            pdf = nil
            failure = nil
            do {
                let data = try await workspace.disk.data(digest)
                guard let document = PDFDocument(data: data), !document.isLocked else {
                    throw Problem.message("The saved PDF could not be opened on this device.")
                }
                let start = anchor?.page ?? UserDefaults.standard.integer(forKey: placeKey)
                control.page = min(document.pageCount, max(1, start))
                if anchor == nil, let point = UserDefaults.standard.array(forKey: placeKey + ".line") as? [Double],
                   point.count == 3, point[0] == CGFloat(control.page) {
                    control.readingPoint = CGPoint(x: point[1], y: point[2])
                }
                printer = PaperPrinter(data: data)
                let preferred = UserDefaults.standard.object(forKey: modeKey) as? Bool ?? (sizeClass == .compact)
                if let quote = anchor?.quote.nonempty, let page = document.page(at: control.page - 1),
                   let text = page.string {
                    let range = (text as NSString).range(of: quote, options: .caseInsensitive)
                    if range.location != NSNotFound {
                        let box = page.bounds(for: .cropBox)
                        let start = page.characterBounds(at: range.location)
                        control.readingPoint = CGPoint(x: start.midX - box.minX, y: box.maxY - start.midY)
                    }
                }
                reading = preferred && anchor?.region == nil
                pdf = document
                if let anchor, let unitID = anchor.unit { activeUnit = source.units.first { $0.id == unitID } }
            } catch {
                failure = error.localizedDescription
            }
        }
        .sheet(isPresented: $info) {
            NavigationStack {
                sidebar
                    .navigationTitle("Source")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { info = false } } }
            }
        }
        .sheet(item: $drafting) { AnnotationEditor(draft: $0).environment(workspace) }
        .alert("Go to page", isPresented: $askingForPage) {
            TextField("Page number", text: $pageInput).keyboardType(.numberPad)
            Button("Go") {
                if let page = Int(pageInput), page >= 1 && page <= (pdf?.pageCount ?? 0) { control.jump(page) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Enter a page from 1 to \(pdf?.pageCount ?? 0).")
        }
    }

    @ViewBuilder
    private var readingArea: some View {
        if reading, let printer {
            ReadingView(printer: printer, source: source, control: control) { page, rect in
                control.page = page
                control.readingPoint = rect.map { CGPoint(x: $0.midX, y: $0.midY) }
                originalRect = rect
                reading = false
            }
        } else if let pdf {
            PDFPane(document: pdf, control: control, anchor: anchor, originalRect: originalRect)
                .id(vertical)
                .overlay {
                    if choosingRegion {
                        Rectangle()
                            .fill(Color.black.opacity(0.06))
                            .overlay(alignment: .topLeading) {
                                if let box = selectionRect {
                                    Rectangle().fill(Theme.accent.opacity(0.2))
                                        .overlay { Rectangle().strokeBorder(Theme.accent, lineWidth: 2) }
                                        .frame(width: box.width, height: box.height).offset(x: box.minX, y: box.minY)
                                }
                            }
                            .gesture(DragGesture(minimumDistance: 4)
                                .onChanged { selectionRect = $0.rectangle }
                                .onEnded { value in
                                    choosingRegion = false
                                    selectionRect = nil
                                    if let draft = control.region(from: saved, location: value.rectangle, unit: activeUnit) {
                                        drafting = draft
                                    } else {
                                        workspace.alert = "Drag across a region on one visible page."
                                    }
                                }
                            )
                            .accessibilityLabel("Drag across the region you want to annotate")
                    }
                }
        } else if let failure {
            ContentUnavailableView("PDF unavailable", systemImage: "doc.questionmark", description: Text(failure))
        } else {
            ProgressView("Opening PDF").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func open(_ unit: SourceUnit) {
        activeUnit = unit
        var position: CGPoint?
        if let page = pdf?.page(at: unit.first - 1), let text = page.string, let heading = unit.heading {
            let range = (text as NSString).range(of: heading, options: [.caseInsensitive, .backwards])
            if range.location != NSNotFound {
                let start = page.characterBounds(at: range.location)
                let box = page.bounds(for: .cropBox)
                position = CGPoint(x: start.midX - box.minX, y: box.maxY - start.midY)
            }
        }
        control.jump(unit.first, to: position)
        info = false
    }

    private var readerToolbar: some View {
        HStack(spacing: 3) {
            Button("Previous page", systemImage: "chevron.left") { control.step(-1) }
                .labelStyle(.iconOnly).frame(minWidth: 36, minHeight: 44).contentShape(Rectangle()).disabled(control.page <= 1)
            Menu {
                Button("Go to page…", systemImage: "arrow.right.to.line") {
                    pageInput = String(control.page)
                    askingForPage = true
                }
                if !source.units.isEmpty {
                    ForEach(source.units) { unit in
                        Button(unit.title + " · " + unit.label) { open(unit) }
                    }
                }
                if let count = pdf?.pageCount, count <= 40 {
                    ForEach(Array(1...max(count, 1)), id: \.self) { page in
                        Button("Page \(page)") { control.jump(page) }
                    }
                } else {
                    Button("First page") { control.jump(1) }
                    Button("Last page") { control.jump(pdf?.pageCount ?? 1) }
                }
            } label: {
                Text(source.printedPages?[String(control.page)] == nil
                     ? "\(control.page) / \(pdf?.pageCount ?? 0)" : source.pageLabel(control.page))
                    .font(.subheadline.monospacedDigit()).fixedSize()
            }
            .accessibilityLabel("Page \(control.page) of \(pdf?.pageCount ?? 0)")
            Button("Next page", systemImage: "chevron.right") { control.step(1) }
                .labelStyle(.iconOnly).frame(minWidth: 36, minHeight: 44).contentShape(Rectangle()).disabled(control.page >= (pdf?.pageCount ?? 1))
            Spacer(minLength: 4)
            if !choosingRegion {
                Menu {
                    Button(reading ? "Original PDF" : "Reading view",
                           systemImage: reading ? "doc" : "text.alignleft") {
                        originalRect = nil
                        if !reading, let view = control.view, let page = view.currentPage {
                            let crop = page.bounds(for: .cropBox)
                            let top = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.minY + 12), to: page)
                            control.readingPoint = top.y < crop.maxY ? CGPoint(x: top.x - crop.minX, y: crop.maxY - top.y) : nil
                        }
                        reading.toggle()
                        UserDefaults.standard.set(reading, forKey: modeKey)
                    }
                    if reading { ReadingSizeControls() }
                } label: { Label("Reading options", systemImage: "textformat.size").labelStyle(.iconOnly) }
                .frame(minWidth: 42, minHeight: 44)
            }
            if choosingRegion {
                Button("Cancel") { choosingRegion = false; selectionRect = nil }
            } else {
                Menu {
                    if reading {
                        Button("Select text in PDF", systemImage: "text.cursor") { reading = false }
                    } else {
                        Button("Annotate selected text", systemImage: "highlighter") {
                            drafting = control.passage(from: saved, unit: activeUnit)
                        }.disabled(!control.selection)
                    }
                    Button("Select a region", systemImage: "selection.pin.in.out") { reading = false; choosingRegion = true }
                    Button("Annotate this page", systemImage: "note.text.badge.plus") {
                        drafting = PassageDraft(passage: saved.reference(page: control.page))
                    }
                } label: { Label("Annotate", systemImage: "highlighter").labelStyle(.iconOnly).frame(width: 42, height: 44) }
            }
            Button("Source details and annotations", systemImage: "list.bullet") { info = true }
                .labelStyle(.iconOnly).frame(minWidth: 42)
        }
        .buttonStyle(.borderless)
        .controlSize(.large)
        .padding(.horizontal, 12)
        .frame(minHeight: 48)
        .background(.regularMaterial)
        .overlay(alignment: .top) { Divider() }
    }

    private var sidebar: some View {
        Page {
            if !source.units.isEmpty {
                SectionTitle("Contents")
                Panel {
                    ForEach(source.units) { unit in
                        Button {
                            open(unit)
                        } label: { LabeledContent(unit.title, value: source.pageLabel(unit.first)).frame(minHeight: 40) }
                    }
                }
            }
            SectionTitle("Annotations")
            Panel {
                let marks = workspace.state.records(.annotation).filter {
                    if case .annotation(let mark) = $0.record.content { return mark.passage.record == saved.id }
                    return false
                }
                if marks.isEmpty { Subtitle("Select text in the PDF, or use the highlighter to select a region.") }
                ForEach(marks) { item in
                    if case .annotation(let mark) = item.record.content {
                        Button {
                            info = false
                            path.pages.append(.record(item.id))
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.title)
                                if let page = mark.passage.page { Subtitle(source.pageLabel(page)) }
                            }
                        }
                    }
                }
            }
            SourceMetadata(source: source)
        }
    }
}

private extension DragGesture.Value {
    var rectangle: CGRect {
        CGRect(x: min(startLocation.x, location.x), y: min(startLocation.y, location.y),
               width: abs(location.x - startLocation.x), height: abs(location.y - startLocation.y))
    }
}

private struct PDFPane: UIViewRepresentable {
    let document: PDFDocument
    let control: ReaderControl
    let anchor: Reference?
    let originalRect: CGRect?

    func makeCoordinator() -> Coordinator { Coordinator(control: control) }

    func makeUIView(context: Context) -> PDFView {
        let view = InitialPagePDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = UIColor(Theme.mist)
        view.document = document
        control.view = view
        let start = control.page
        let coordinator = context.coordinator
        view.afterInitialLayout = { view in
            guard control.view === view, let page = document.page(at: start - 1) else { return }
            control.jump(start, to: control.readingPoint)
            if let rect = originalRect {
                let crop = page.bounds(for: .cropBox)
                let area = CGRect(x: rect.minX + crop.minX, y: crop.maxY - rect.maxY, width: rect.width, height: rect.height)
                view.go(to: area, on: page)
            } else if let anchor, anchor.page == start {
                Self.highlight(anchor, on: page, in: view)
            }
            coordinator.observe(view)
        }
        return view
    }

    private static func highlight(_ anchor: Reference, on page: PDFPage, in view: PDFView) {
        if let area = anchor.region {
            let rect = area.rect(in: page)
            let highlight = PDFAnnotation(bounds: rect, forType: .square, withProperties: nil)
            highlight.color = UIColor.systemTeal
            highlight.interiorColor = UIColor.systemTeal.withAlphaComponent(0.15)
            page.addAnnotation(highlight)
            view.go(to: rect, on: page)
        } else if let quote = anchor.quote.nonempty, let text = page.string {
            let range = (text as NSString).range(of: quote, options: .caseInsensitive)
            if range.location != NSNotFound, let match = page.selection(for: range) {
                view.setCurrentSelection(match, animate: false)
                view.go(to: match)
            }
        }
    }

    func updateUIView(_ view: PDFView, context: Context) {}

    static func dismantleUIView(_ uiView: PDFView, coordinator: Coordinator) {
        coordinator.remove()
        if coordinator.control.view === uiView { coordinator.control.view = nil }
    }

    @MainActor
    final class Coordinator {
        let control: ReaderControl
        private var observers: [NSObjectProtocol] = []

        init(control: ReaderControl) { self.control = control }

        func observe(_ view: PDFView) {
            for name in [Notification.Name.PDFViewPageChanged, .PDFViewSelectionChanged] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: view, queue: .main) { [weak self, weak view] _ in
                    Task { @MainActor in
                        guard let self, let view, self.control.view === view, let document = view.document else { return }
                        if let current = view.currentPage { self.control.page = document.index(for: current) + 1 }
                        self.control.selection = view.currentSelection?.string?.nonempty != nil
                    }
                })
            }
        }

        func remove() {
            for observer in observers { NotificationCenter.default.removeObserver(observer) }
            observers.removeAll()
        }
    }
}

private final class InitialPagePDFView: PDFView {
    var afterInitialLayout: ((PDFView) -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        guard window != nil, !bounds.isEmpty, let action = afterInitialLayout else { return }
        afterInitialLayout = nil
        Task { @MainActor [weak self] in
            if let self { action(self) }
        }
    }
}

struct AnnotationEditor: View {
    @Environment(MobileWorkspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    let draft: PassageDraft
    @State private var title = ""
    @State private var idea = ""
    @State private var question = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Passage") {
                    Subtitle(draft.passage.locator.nonempty ?? "Selected passage")
                    if let image = draft.snapshot.flatMap(UIImage.init(data:)) {
                        Image(uiImage: image).resizable().scaledToFit()
                            .accessibilityLabel("Selected PDF region")
                    }
                    if draft.passage.quote.nonempty != nil {
                        Text(draft.passage.quote).font(.callout).textSelection(.enabled)
                    }
                }
                Section("Annotation") {
                    TextField("Title", text: $title)
                    TextField("Idea", text: $idea, axis: .vertical).lineLimit(3...8)
                    TextField("Question", text: $question, axis: .vertical).lineLimit(3...8)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.paper)
            .navigationTitle("Annotate passage")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let label = title.nonempty ?? idea.nonempty?.clipped(70) ?? question.nonempty?.clipped(70) ?? "Passage"
                        Task {
                            if await workspace.run({
                                try await workspace.disk.annotate(draft.passage, title: label, idea: idea,
                                                                  question: question, snapshot: draft.snapshot)
                            }) { dismiss() }
                        }
                    }.disabled(workspace.busy || (idea.nonempty == nil && question.nonempty == nil))
                }
            }
        }
    }
}
