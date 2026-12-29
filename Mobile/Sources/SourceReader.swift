import PDFKit
import SwiftUI

struct PassageDraft: Identifiable {
    let id = UUID()
    var passage: Reference
    var snapshot: Data?
}

@MainActor @Observable
final class ReaderControl {
    let history = PDFHistory()
    weak var view: PDFView?
    var page = 1
    @ObservationIgnored var data = Data()
    @ObservationIgnored var resumePoint: CGPoint?
    var selection = false
    var unit: SourceUnit?

    func position(on page: PDFPage, heading: String) -> CGPoint? {
        guard let text = page.string else { return nil }
        let range = (text as NSString).range(of: heading, options: [.caseInsensitive, .backwards])
        guard range.location != NSNotFound, let title = page.selection(for: range) else { return nil }
        let transform = page.readingTransform
        let box = page.bounds(for: .cropBox).applying(transform)
        let start = title.bounds(for: page).applying(transform)
        guard !start.isEmpty, start.intersects(box) else { return nil }
        return CGPoint(x: start.midX - box.minX, y: max(0, box.maxY - start.maxY - 20))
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
        view.go(to: PDFDestination(page: sheet, at: point))
        return true
    }

    func jump(_ page: Int, to point: CGPoint? = nil) {
        guard let view, let target = view.document?.page(at: page - 1) else { return }
        view.clearSelection()
        let location = target.pageRect(fromTopLeft: CGRect(x: 0, y: point?.y ?? 0, width: 0, height: 0))
        view.go(to: PDFDestination(page: target, at: location.origin))
        self.page = page
    }

    func visiblePoint() -> CGPoint? {
        guard let view, let current = view.document?.page(at: page - 1) else { return nil }
        let transform = current.readingTransform
        let box = current.bounds(for: .cropBox).applying(transform)
        let top = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.minY), to: current).applying(transform)
        guard top.y < box.maxY, top.y > box.minY else { return nil }
        return CGPoint(x: top.x - box.minX, y: box.maxY - top.y)
    }

    func step(_ change: Int) { jump(page + change) }

    func passage(from saved: Saved) -> PassageDraft? {
        guard let view, let document = view.document, let selected = view.currentSelection,
              let page = selected.pages.first, let quote = selected.quote(on: page) else { return nil }
        let pageNumber = document.index(for: page) + 1
        let activeUnit = unit.flatMap { ($0.first...$0.last).contains(pageNumber) ? $0 : nil }
        let area = SelectionRegion.capture(page: page, crop: selected.bounds(for: page))
        let selection = saved.reference(page: pageNumber, unit: activeUnit?.id, quote: quote, region: area)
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
        let activeUnit = unit.flatMap { ($0.first...$0.last).contains(pageNumber) ? $0 : nil }
        let quote = page.selection(for: crop)?.string ?? ""
        return PassageDraft(passage: saved.reference(page: pageNumber, unit: activeUnit?.id, quote: quote, region: area),
                            snapshot: snapshot)
    }
}

struct SourceReader: View {
    @Environment(ReadingPath.self) private var path
    @Environment(\.scenePhase) private var phase
    @Environment(MobileWorkspace.self) private var workspace
    let saved: Saved
    let source: Source
    let digest: String
    let anchor: Reference?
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

    var body: some View {
        GeometryReader { frame in
            let wide = frame.size.width >= 1080 && frame.size.width > frame.size.height
            HStack(spacing: 0) {
                if wide && showContents && pdf != nil {
                    PDFContents(source: source, control: control, open: open)
                        .frame(width: min(304, frame.size.width * 0.215))
                    Divider()
                }
                VStack(spacing: 0) {
                    readingArea
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.paper)
                    if pdf != nil {
                        if !wide && previewPages {
                            PagePreviews(control: control, horizontal: true).frame(height: 130)
                        }
                        readerToolbar(wide: wide)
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
            ToolbarItem(placement: .topBarTrailing) {
                Button("Ask on Mac", systemImage: "bubble.left") {
                    let selected = control.passage(from: saved)?.passage
                    let page = selected?.page ?? control.page
                    let excerpt = selected?.quote.nonempty ?? pdf?.page(at: page - 1)?.string ?? ""
                    path.excerpt = ReadingExcerpt(saved, text: excerpt, page: source.pageLabel(page))
                }
                .disabled(pdf == nil)
            }
        }
        .onDisappear { savePosition() }
        .onChange(of: phase) { _, phase in
            if phase != .active { savePosition() }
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
                guard let document = PDFDocument(data: data), !document.isLocked, document.pageCount > 0 else {
                    throw Problem.message("The saved PDF could not be opened on this device.")
                }
                let start = anchor?.page ?? UserDefaults.standard.integer(forKey: placeKey)
                control.page = min(document.pageCount, max(1, start))
                control.resumePoint = nil
                if anchor == nil, let point = UserDefaults.standard.array(forKey: placeKey + ".line") as? [Double],
                   point.count == 3, point[0] == CGFloat(control.page) {
                    control.resumePoint = CGPoint(x: point[1], y: point[2])
                }
                control.data = data
                pdf = document
                if let anchor, let unitID = anchor.unit { control.unit = source.units.first { $0.id == unitID } }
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
                if let targetPage { control.jump(targetPage) }
            }
            .disabled(targetPage == nil)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Enter a page from 1 to \(pdf?.pageCount ?? 0).")
        }
    }

    private func savePosition() {
        guard control.view != nil else { return }
        let bookmark = control.visiblePoint().map { [CGFloat(control.page), $0.x, $0.y] }
        UserDefaults.standard.set(bookmark, forKey: placeKey + ".line")
    }

    private var targetPage: Int? {
        guard let number = Int(pageInput.trimmed), number >= 1, number <= (pdf?.pageCount ?? 0) else { return nil }
        return number
    }

    @ViewBuilder
    private var readingArea: some View {
        if let pdf {
            PDFPane(document: pdf, control: control, anchor: anchor)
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
            ContentUnavailableView("PDF unavailable", systemImage: "doc.questionmark", description: Text(failure))
        } else {
            ProgressView("Opening PDF").frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func open(_ unit: SourceUnit) {
        control.unit = unit
        var position: CGPoint?
        if let page = pdf?.page(at: unit.first - 1), let heading = unit.heading {
            position = control.position(on: page, heading: heading)
        }
        control.jump(unit.first, to: position)
        info = false
    }

    private func readerToolbar(wide: Bool) -> some View {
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
                if !source.units.isEmpty && !(wide && showContents) {
                    Menu("Contents", systemImage: "list.bullet") {
                        ForEach(source.units) { unit in
                            Button(unit.title + " · " + unit.label) { open(unit) }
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
                PDFHistoryActions(history: control.history)
            } label: {
                Text(source.printedPages?[String(control.page)] == nil
                     ? "\(control.page) / \(pdf?.pageCount ?? 0)" : source.pageLabel(control.page))
                    .font(.subheadline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8).frame(minHeight: 44)
            }
            .accessibilityLabel("Page \(control.page) of \(pdf?.pageCount ?? 0)")
            Button("Next page", systemImage: "chevron.right") { control.step(1) }
                .labelStyle(.iconOnly).frame(minWidth: 36, minHeight: 44).contentShape(Rectangle()).disabled(control.page >= (pdf?.pageCount ?? 1))
            Spacer(minLength: 4)
            if !choosingRegion {
                if control.history.canGoBack {
                    Button("Back in PDF", systemImage: "arrow.uturn.backward", action: control.history.back)
                        .labelStyle(.iconOnly).frame(minWidth: 40, minHeight: 44)
                }
                Button("Find in PDF", systemImage: "magnifyingglass") {
                    control.view?.findInteraction.presentFindNavigator(showingReplace: false)
                }
                .labelStyle(.iconOnly).frame(minWidth: 40, minHeight: 44)
                .keyboardShortcut("f")
                Menu {
                    Button("Fit text width", systemImage: "text.justify") {
                        if !control.fitWidth(ofText: true) {
                            workspace.alert = "No selectable text on this page. Pinch to zoom."
                        }
                    }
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
            if choosingRegion {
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

    func makeCoordinator() -> Coordinator { Coordinator(control: control) }

    func makeUIView(context: Context) -> PDFView {
        let view = ReadingPDFView()
        view.displayBox = .cropBox
        view.displayMode = .singlePageContinuous
        view.autoScales = true
        view.isFindInteractionEnabled = true
        view.backgroundColor = UIColor(white: 0.92, alpha: 1)
        view.document = document
        let start = control.page
        let coordinator = context.coordinator
        view.afterInitialLayout = { view in
            guard view.window != nil, let page = document.page(at: start - 1) else { return }
            control.view = view
            if start != 1 || control.resumePoint != nil {
                control.jump(start, to: control.resumePoint)
            }
            if let anchor, anchor.page == start {
                Self.highlight(anchor, on: page, in: view)
            }
            coordinator.observe(view)
            control.history.observe(view)
            control.selection = view.currentSelection?.string?.nonempty != nil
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
        if coordinator.control.view === uiView {
            coordinator.control.history.observe(nil)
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

final class ReadingPDFView: PDFView {
    override var currentDestination: PDFDestination? {
        guard document != nil, !bounds.isEmpty,
              let page = page(for: CGPoint(x: bounds.midX, y: bounds.minY + 1), nearest: true) else {
            return super.currentDestination
        }
        return PDFDestination(page: page, at: convert(bounds.origin, to: page))
    }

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
