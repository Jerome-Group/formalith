import PDFKit
import SwiftUI

struct PassageDraft: Identifiable {
    let id = UUID()
    var passage: Reference
    var snapshot: Data?
}

struct PDFPosition: Codable {
    var page: Int
    var offset: CGPoint = .zero
    var visibleWidth: CGFloat?
    var unit: UUID?

    static func initial(key: String, pageCount: Int, anchor: Reference?) -> Self {
        let defaults = UserDefaults.standard
        let number = anchor?.page ?? defaults.integer(forKey: key)
        var start = Self(page: min(pageCount, max(1, number)), unit: anchor?.unit)
        guard anchor == nil else { return start }
        if let data = defaults.data(forKey: key + ".viewport"),
           let saved = try? Codec.decode(Self.self, data), saved.page == start.page { return saved }
        if let old = defaults.array(forKey: key + ".line") as? [Double],
           old.count == 3, old[0] == CGFloat(start.page) {
            start.offset.y = old[2]
        }
        return start
    }

    func save(key: String) {
        let defaults = UserDefaults.standard
        defaults.set(page, forKey: key)
        defaults.set(try? Codec.encode(self), forKey: key + ".viewport")
        defaults.removeObject(forKey: key + ".line")
    }
}

@MainActor @Observable
final class ReaderControl: PDFNavigation {
    weak var view: ReadingPDFView?
    var page = 1
    var selection = false
    var unit: UUID?
    @ObservationIgnored var data = Data()
    @ObservationIgnored var start = PDFPosition(page: 1)
    @ObservationIgnored var resuming = false
    private var history = PDFHistory<PDFPosition>()

    var canGoBack: Bool { history.canGoBack }
    var canGoForward: Bool { history.canGoForward }

    func back() {
        if let position, let target = history.back(from: position) { restore(target) }
    }

    func forward() {
        if let position, let target = history.forward(from: position) { restore(target) }
    }

    func followLink() {
        if let position { history.leave(position) }
        unit = nil
    }

    var position: PDFPosition? {
        guard let view, let sheet = view.document?.page(at: page - 1), !view.bounds.isEmpty else { return nil }
        let transform = sheet.readingTransform
        let paper = sheet.bounds(for: .cropBox).applying(transform)
        let visible = view.convert(view.bounds, to: sheet).applying(transform)
        let offset = CGPoint(x: max(0, visible.minX - paper.minX), y: max(0, paper.maxY - visible.maxY))
        let manual = abs(view.scaleFactor - view.scaleFactorForSizeToFit) > 0.001
        return PDFPosition(page: page, offset: offset, visibleWidth: manual ? visible.width : nil, unit: unit)
    }

    func remember(_ key: String) {
        guard let position else { return }
        start = position
        resuming = true
        position.save(key: key)
    }

    func restore(_ spot: PDFPosition) {
        guard let view, let target = view.document?.page(at: spot.page - 1) else { return }
        view.clearSelection()
        if let width = spot.visibleWidth, width > 0 {
            view.autoScales = false
            view.scaleFactor = min(view.maxScaleFactor, max(view.minScaleFactor, view.bounds.width / width))
        } else if !view.autoScales {
            view.autoScales = true
        }
        let size = target.bounds(for: .cropBox).applying(target.readingTransform).size
        let maximumX = max(0, size.width - view.bounds.width / view.scaleFactor)
        let offset = CGPoint(x: min(spot.offset.x, maximumX), y: min(spot.offset.y, size.height))
        let location = target.pageRect(fromTopLeft: CGRect(origin: offset, size: .zero))
        view.display(PDFDestination(page: target, at: location.origin))
        page = spot.page
        unit = spot.unit
    }

    func jump(_ page: Int, to offset: CGFloat = 0, unit: UUID? = nil) {
        guard let view, view.document?.page(at: page - 1) != nil, let here = position else { return }
        history.leave(here)
        restore(PDFPosition(page: page, offset: CGPoint(x: here.offset.x, y: offset),
                            visibleWidth: here.visibleWidth, unit: unit))
    }

    func headingOffset(on page: PDFPage, heading: String) -> CGFloat? {
        guard let text = page.string else { return nil }
        let range = (text as NSString).range(of: heading, options: [.caseInsensitive, .backwards])
        guard range.location != NSNotFound, let title = page.selection(for: range) else { return nil }
        let transform = page.readingTransform
        let box = page.bounds(for: .cropBox).applying(transform)
        let start = title.bounds(for: page).applying(transform)
        guard !start.isEmpty, start.intersects(box) else { return nil }
        return max(0, box.maxY - start.maxY - 20)
    }

    func fitWidth(ofText: Bool) -> Bool {
        guard let view, let sheet = view.document?.page(at: page - 1), view.bounds.width > 24 else { return false }
        let transform = sheet.readingTransform
        let bounds = sheet.bounds(for: .cropBox)
        let paper = bounds.applying(transform)
        let viewport = view.convert(view.bounds, to: sheet).applying(transform)
        var x = paper.minX
        if ofText {
            guard let selection = sheet.selection(for: bounds) else { return false }
            let text = selection.bounds(for: sheet).intersection(bounds).applying(transform)
            guard !text.isEmpty else { return false }
            let width = max(text.width, paper.width * 0.55)
            let scale = min(view.maxScaleFactor, max(view.scaleFactorForSizeToFit, (view.bounds.width - 24) / width))
            view.autoScales = false
            view.scaleFactor = scale
            x = max(paper.minX, text.midX - view.bounds.width / (2 * scale))
        } else {
            view.autoScales = true
        }
        let point = CGPoint(x: x, y: min(paper.maxY, viewport.maxY)).applying(transform.inverted())
        view.display(PDFDestination(page: sheet, at: point))
        return true
    }

    func step(_ change: Int) { jump(page + change) }

    func passage(from saved: Saved) -> PassageDraft? {
        guard let view, let document = view.document, let selected = view.currentSelection,
              let page = selected.pages.first, let quote = selected.quote(on: page) else { return nil }
        let pageNumber = document.index(for: page) + 1
        let area = SelectionRegion.capture(page: page, crop: selected.bounds(for: page))
        let unit = saved.record.content.source?.passageUnit(on: pageNumber, quote: quote, text: page.string)
        let selection = saved.reference(page: pageNumber, unit: unit, quote: quote, region: area)
        return PassageDraft(passage: selection)
    }

    func region(from saved: Saved, location: CGRect) -> PassageDraft? {
        guard let view, let document = view.document,
              let page = view.page(for: CGPoint(x: location.midX, y: location.midY), nearest: false) else { return nil }
        let bounds = page.bounds(for: .cropBox)
        let crop = view.convert(location, to: page).standardized.intersection(bounds)
        guard let area = SelectionRegion.capture(page: page, crop: crop),
              let snapshot = try? area.png(from: page) else { return nil }
        let pageNumber = document.index(for: page) + 1
        let quote = page.selection(for: crop)?.string?.pdfReadingText ?? ""
        let unit = saved.record.content.source?.passageUnit(on: pageNumber, quote: quote, text: page.string)
        let passage = saved.reference(page: pageNumber, unit: unit, quote: quote, region: area)
        return PassageDraft(passage: passage, snapshot: snapshot)
    }
}

struct SourceReader: View {
    @Environment(ReadingPath.self) private var path
    @Environment(\.scenePhase) private var phase
    @Environment(MobileWorkspace.self) private var workspace
    let saved: Saved
    let digest: String
    let anchor: Reference?
    var showFiles: (() -> Void)?
    private var source: Source? { saved.record.content.source }
    private var fileLabel: String { saved.kind == .manuscript ? "Show LaTeX" : "Build details" }
    @State private var control = ReaderControl()
    @State private var pdf: PDFDocument?
    @State private var failure: String?
    @State private var info = false
    @AppStorage("showPDFContents") private var showContents = true
    @State private var previewPages = false
    private var placeKey: String { "place." + digest }
    @State private var choosingRegion = false
    @State private var selectionRect: CGRect?
    @State private var drafting: PassageDraft?
    @State private var askingForPage = false
    @State private var pageInput = ""

    private var practicePage: Reference {
        let unit = source?.uniqueUnit(on: control.page, preferred: control.unit)?.id
        return saved.reference(page: control.page, unit: unit)
    }

    private var exercises: [Saved] {
        guard source != nil, pdf != nil else { return [] }
        return ReadingExercises(workspace.state).at(practicePage)
    }

    var body: some View {
        GeometryReader { frame in
            let wide = frame.size.width >= 1080 && frame.size.width > frame.size.height &&
                ((pdf?.pageCount ?? 0) > 1 || source?.units.isEmpty == false)
            HStack(spacing: 0) {
                if wide && showContents, let pdf {
                    Group {
                        if let source {
                            PDFContents(source: source, control: control, count: pdf.pageCount, open: open)
                        } else {
                            PagePreviews(control: control, count: pdf.pageCount, horizontal: false)
                        }
                    }
                    .frame(width: min(304, frame.size.width * 0.215))
                    Divider()
                }
                VStack(spacing: 0) {
                    readingArea
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.paper)
                    if let pdf {
                        if !wide && previewPages {
                            PagePreviews(control: control, count: pdf.pageCount, horizontal: true).frame(height: 130)
                        }
                        readerToolbar(wide: wide, quickFit: frame.size.width >= 410)
                    }
                }
            }
            .toolbar {
                if wide {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Contents", systemImage: "sidebar.left") {
                            showContents.toggle()
                        }
                    }
                }
            }
        }
        .toolbar {
            let practice = exercises
            let links = workspace.state.paperLinks(for: saved)
            if !links.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    if links.count == 1, let ref = links.first {
                        Button("Read source", systemImage: "book") { path.follow(ref) }
                    } else {
                        Menu("Sources", systemImage: "books.vertical") {
                            ForEach(links, id: \.self) { ref in
                                Button(workspace.state.current[ref.record]?.caption(for: ref) ?? "Source") {
                                    path.follow(ref)
                                }
                            }
                        }
                    }
                }
            }
            if let first = practice.first {
                ToolbarItem(placement: .topBarTrailing) {
                    if practice.count == 1 {
                        Button("Practice this page", systemImage: "checklist") {
                            practiceFromHere(first)
                        }
                        .accessibilityHint(first.title)
                    } else {
                        Menu("Practice this page", systemImage: "checklist") {
                            ForEach(practice) { item in
                                Button(MathLabel.plain(item.title)) { practiceFromHere(item) }
                            }
                        }
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Ask about this", systemImage: "bubble.left") {
                    let selected = control.passage(from: saved)?.passage
                    let page = selected?.page ?? control.page
                    let excerpt = selected?.quote.nonempty ?? source?.transcription(page)?.passage
                        ?? pdf?.page(at: page - 1)?.string?.pdfReadingText ?? ""
                    path.excerpt = ReadingExcerpt(saved, text: excerpt, page: source?.pageLabel(page) ?? "p. \(page)",
                                                  origin: selected ?? saved.reference(page: page))
                }
                .disabled(pdf == nil)
            }
        }
        .onDisappear { control.remember(placeKey) }
        .onChange(of: phase) { _, phase in
            if phase != .active { control.position?.save(key: placeKey) }
        }
        .onChange(of: control.page) { _, number in
            if (1...max(1, pdf?.pageCount ?? 1)).contains(number) {
                UserDefaults.standard.set(number, forKey: placeKey)
            }
        }
        .task(id: digest) {
            guard pdf == nil else { return }
            failure = nil
            do {
                let data = try await workspace.disk.data(digest)
                try Task.checkCancellation()
                guard let document = PDFDocument(data: data), !document.isLocked, document.pageCount > 0 else {
                    throw Problem.message("The saved PDF could not be opened on this device.")
                }
                control.start = PDFPosition.initial(key: placeKey, pageCount: document.pageCount, anchor: anchor)
                control.page = control.start.page
                control.data = data
                pdf = document
                #if DEBUG
                if CommandLine.arguments.contains("--formalith-audit"), CommandLine.arguments.contains("--formalith-metadata") { info = true }
                #endif
            } catch is CancellationError {
                return
            } catch {
                failure = error.localizedDescription
            }
        }
        .sheet(isPresented: $info) {
            NavigationStack {
                if let source {
                    sidebar(source)
                        .navigationTitle("Source")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { info = false } } }
                }
            }
        }
        .sheet(item: $drafting) { AnnotationEditor(draft: $0).environment(workspace) }
        .alert("Go to page", isPresented: $askingForPage) {
            TextField("Page number", text: $pageInput).keyboardType(.numberPad)
            Button("Go") {
                if let targetPage { control.jump(targetPage) }
            }
            .disabled(targetPage == nil)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Enter a page from 1 to \(pdf?.pageCount ?? 0).")
        }
    }

    private var targetPage: Int? {
        guard let number = Int(pageInput.trimmed), number >= 1, number <= (pdf?.pageCount ?? 0) else { return nil }
        return number
    }

    @ViewBuilder
    private var readingArea: some View {
        if let pdf {
            PDFPane(document: pdf, control: control, anchor: anchor, placeKey: placeKey)
                .id(ObjectIdentifier(pdf))
                .modifier(PDFPaperStyle())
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
                                    if let draft = control.region(from: saved, location: value.rectangle) {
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
            ContentUnavailableView {
                Label("PDF unavailable", systemImage: "doc.questionmark")
            } description: {
                Text(failure)
            } actions: {
                if let showFiles { Button(fileLabel, action: showFiles) }
            }
        } else {
            ProgressView("Opening PDF").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func open(_ unit: SourceUnit) {
        var offset: CGFloat = 0
        if let page = pdf?.page(at: unit.first - 1), let heading = unit.heading {
            offset = control.headingOffset(on: page, heading: heading) ?? 0
        }
        control.jump(unit.first, to: offset, unit: unit.id)
        info = false
    }

    private func practiceFromHere(_ exercise: Saved) {
        control.remember(placeKey)
        path.practice(exercise.id, from: practicePage)
    }

    private var pageIndicator: String {
        if let source, source.printedPages?[String(control.page)] != nil { return source.pageLabel(control.page) }
        return "\(control.page) / \(pdf?.pageCount ?? 0)"
    }

    private func fitText() {
        if !control.fitWidth(ofText: true) {
            workspace.alert = "No selectable text on this page. Pinch to zoom."
        }
    }

    private func readerToolbar(wide: Bool, quickFit: Bool) -> some View {
        HStack(spacing: 3) {
            Button("Previous page", systemImage: "chevron.left") { control.step(-1) }
                .labelStyle(.iconOnly).frame(minWidth: 36, minHeight: 44).contentShape(Rectangle()).disabled(control.page <= 1)
            Menu {
                Button("Go to page…", systemImage: "arrow.right.to.line") {
                    pageInput = ""
                    askingForPage = true
                }
                if !wide {
                    Toggle("Page previews", systemImage: "rectangle.split.3x1", isOn: $previewPages)
                }
                if let source, !source.units.isEmpty && !(wide && showContents) {
                    Menu("Contents", systemImage: "list.bullet") {
                        ForEach(source.units) { unit in
                            Button(MathLabel.plain(unit.title + " · " + unit.label)) { open(unit) }
                        }
                    }
                }
                if let count = pdf?.pageCount, count <= 6 {
                    ForEach(Array(1...max(count, 1)), id: \.self) { page in
                        Button("Page \(page)") { control.jump(page) }
                    }
                } else {
                    Button("First page") { control.jump(1) }
                    Button("Last page") { control.jump(pdf?.pageCount ?? 1) }
                }
                Divider()
                PDFHistoryActions(history: control)
            } label: {
                Text(pageIndicator)
                    .font(.subheadline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8).frame(minHeight: 44)
            }
            .accessibilityLabel("Page \(control.page) of \(pdf?.pageCount ?? 0)")
            Button("Next page", systemImage: "chevron.right") { control.step(1) }
                .labelStyle(.iconOnly).frame(minWidth: 36, minHeight: 44).contentShape(Rectangle()).disabled(control.page >= (pdf?.pageCount ?? 1))
            Spacer(minLength: 4)
            if !choosingRegion {
                if control.canGoBack {
                    Button("Back in PDF", systemImage: "arrow.uturn.backward", action: control.back)
                        .labelStyle(.iconOnly).frame(minWidth: 40, minHeight: 44)
                }
                Button("Find in PDF", systemImage: "magnifyingglass") {
                    control.view?.findInteraction.presentFindNavigator(showingReplace: false)
                }
                .labelStyle(.iconOnly).frame(minWidth: 40, minHeight: 44)
                .keyboardShortcut("f")
                if quickFit {
                    Button("Toggle text width", systemImage: "arrow.left.and.right.text.vertical") {
                        if control.view?.autoScales == false { _ = control.fitWidth(ofText: false) }
                        else { fitText() }
                    }
                    .labelStyle(.iconOnly).frame(width: 44, height: 44)
                }
                Menu {
                    Button("Fit text width", systemImage: "text.justify", action: fitText)
                    Button("Fit page width", systemImage: "arrow.left.and.right") {
                        _ = control.fitWidth(ofText: false)
                    }
                    Divider()
                    PDFPaperPicker()
                } label: {
                    Label("PDF appearance", systemImage: "circle.lefthalf.filled")
                        .labelStyle(.iconOnly).frame(width: 44, height: 44)
                }
            }
            if let showFiles {
                Button(fileLabel, systemImage: saved.kind == .manuscript ? "chevron.left.forwardslash.chevron.right" : "list.bullet",
                       action: showFiles)
                    .labelStyle(.iconOnly).frame(width: 44, height: 44)
            } else if choosingRegion {
                Button("Cancel") { choosingRegion = false; selectionRect = nil }
            } else {
                Menu {
                    Button("Annotate selected text", systemImage: "highlighter") {
                        drafting = control.passage(from: saved)
                    }.disabled(!control.selection)
                    Button("Select a region", systemImage: "selection.pin.in.out") { choosingRegion = true }
                    Button("Annotate this page", systemImage: "note.text.badge.plus") {
                        drafting = PassageDraft(passage: saved.reference(page: control.page))
                    }
                } label: { Label("Annotate", systemImage: "highlighter").labelStyle(.iconOnly).frame(width: 42, height: 44) }
            }
            if source != nil {
                Button("Source details and annotations", systemImage: "list.bullet") { info = true }
                    .labelStyle(.iconOnly).frame(minWidth: 42)
            }
        }
        .buttonStyle(.borderless)
        .controlSize(.large)
        .padding(.horizontal, 12)
        .frame(minHeight: 48)
        .background(.regularMaterial)
        .overlay(alignment: .top) { Divider() }
    }

    private func sidebar(_ source: Source) -> some View {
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
                                Text(mathLabel: item.title)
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

struct PDFPane: UIViewRepresentable {
    let document: PDFDocument
    let control: ReaderControl
    let anchor: Reference?
    let placeKey: String?
    var continuous = true

    func makeCoordinator() -> Coordinator { Coordinator(control: control) }

    func makeUIView(context: Context) -> PDFView {
        let view = ReadingPDFView()
        view.displayBox = .cropBox
        view.displayMode = continuous ? .singlePageContinuous : .singlePage
        view.autoScales = true
        view.isFindInteractionEnabled = true
        view.backgroundColor = UIColor(white: 0.92, alpha: 1)
        view.document = document
        let start = control.start
        let coordinator = context.coordinator
        view.afterInitialLayout = { view in
            guard view.window != nil, let page = document.page(at: start.page - 1) else { return }
            control.view = view
            control.restore(start)
            if !control.resuming, let anchor, anchor.page == start.page {
                Self.highlight(anchor, on: page, in: view)
            }
            view.reader = control
            view.placeKey = placeKey
            coordinator.observe(view)
            control.selection = view.currentSelection?.string?.pdfReadingText != nil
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
            if let range = NamedStatement.passage(quote, in: text),
               let match = page.selection(for: NSRange(range, in: text)) {
                match.color = UIColor.systemTeal.withAlphaComponent(0.28)
                view.highlightedSelections = [match]
                view.go(to: match)
            }
        }
    }

    func updateUIView(_ view: PDFView, context: Context) {}

    static func dismantleUIView(_ uiView: PDFView, coordinator: Coordinator) {
        coordinator.remove()
        if coordinator.control.view === uiView {
            coordinator.control.view?.reader = nil
            coordinator.control.view = nil
        }
    }

    @MainActor
    final class Coordinator {
        let control: ReaderControl
        private var observers: [NSObjectProtocol] = []

        init(control: ReaderControl) { self.control = control }

        func observe(_ view: PDFView) {
            for name in [Notification.Name.PDFViewPageChanged, .PDFViewVisiblePagesChanged, .PDFViewSelectionChanged] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: view, queue: .main) { [weak self, weak view] _ in
                    Task { @MainActor in
                        guard let self, let view, self.control.view === view else { return }
                        if let page = view.readingPage { self.control.page = page }
                        self.control.selection = view.currentSelection?.string?.pdfReadingText != nil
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

extension PDFView {
    var readingPage: Int? {
        guard let document, let top = currentDestination?.page else { return nil }
        let first = document.index(for: top) + 1
        let count = document.pageCount
        if first < count, let last = visiblePages.last, document.index(for: last) == count - 1,
           convert(top.bounds(for: displayBox), from: top).minY < bounds.minY - 1,
           convert(last.bounds(for: displayBox), from: last).maxY <= bounds.maxY + 1 {
            return count
        }
        return first
    }
}

final class ReadingPDFView: SinglePagePDFView {
    override var currentDestination: PDFDestination? {
        guard document != nil, !bounds.isEmpty,
              let page = page(for: CGPoint(x: bounds.midX, y: bounds.minY + 1), nearest: true) else {
            return super.currentDestination
        }
        return PDFDestination(page: page, at: convert(bounds.origin, to: page))
    }

    weak var reader: ReaderControl?
    var placeKey: String?
    var afterInitialLayout: ((ReadingPDFView) -> Void)?

    override func willMove(toWindow newWindow: UIWindow?) {
        if newWindow == nil, window != nil, let placeKey { reader?.remember(placeKey) }
        super.willMove(toWindow: newWindow)
    }

    override func go(to destination: PDFDestination) {
        if destination.page?.document === document { reader?.followLink() }
        super.go(to: destination)
    }

    func display(_ destination: PDFDestination) {
        super.go(to: destination)
    }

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
