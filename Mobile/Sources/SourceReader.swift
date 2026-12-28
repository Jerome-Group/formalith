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
    var selection = false

    func jump(_ page: Int) {
        guard let view, let document = view.document, let target = document.page(at: page - 1) else { return }
        view.go(to: target)
    }

    func step(_ change: Int) { jump(page + change) }

    func passage(from saved: Saved, unit: SourceUnit?) -> PassageDraft? {
        guard let view, let document = view.document, let selected = view.currentSelection,
              let page = selected.pages.first, let quote = selected.string?.nonempty else { return nil }
        let pageNumber = document.index(for: page) + 1
        let activeUnit = unit.flatMap { ($0.first...$0.last).contains(pageNumber) ? $0 : nil }
        let bounds = page.bounds(for: .cropBox)
        let area = normalized(selected.bounds(for: page).intersection(bounds), box: bounds)
        let selection = saved.reference(page: pageNumber, unit: activeUnit?.id, quote: quote, region: area)
        return PassageDraft(passage: selection)
    }

    func region(from saved: Saved, location: CGRect, unit: SourceUnit?) -> PassageDraft? {
        guard let view, let document = view.document,
              let page = view.page(for: CGPoint(x: location.midX, y: location.midY), nearest: false) else { return nil }
        let bounds = page.bounds(for: .cropBox)
        let crop = view.convert(location, to: page).standardized.intersection(bounds)
        guard let area = normalized(crop, box: bounds) else { return nil }
        let pageNumber = document.index(for: page) + 1
        let activeUnit = unit.flatMap { ($0.first...$0.last).contains(pageNumber) ? $0 : nil }
        let quote = page.selection(for: crop)?.string ?? ""
        let snapshot = image(for: page, crop: crop)
        return PassageDraft(passage: saved.reference(page: pageNumber, unit: activeUnit?.id, quote: quote, region: area),
                            snapshot: snapshot)
    }

    private func normalized(_ crop: CGRect, box: CGRect) -> SelectionRegion? {
        guard !crop.isNull, crop.width > 0, crop.height > 0, box.width > 0, box.height > 0 else { return nil }
        return SelectionRegion(x: (crop.minX - box.minX) / box.width,
                               y: (crop.minY - box.minY) / box.height,
                               width: crop.width / box.width, height: crop.height / box.height)
    }

    private func image(for page: PDFPage, crop: CGRect) -> Data? {
        // PDFKit rasterizes page rotation and crop-box coordinates.
        guard page.rotation == 0 else { return nil }
        let box = page.bounds(for: .cropBox)
        let scale = min(2, 1600 / max(box.width, box.height))
        let size = CGSize(width: box.width * scale, height: box.height * scale)
        let image = page.thumbnail(of: size, for: .cropBox)
        guard let pixels = image.cgImage else { return nil }
        let width = CGFloat(pixels.width) / box.width
        let height = CGFloat(pixels.height) / box.height
        let rect = CGRect(x: (crop.minX - box.minX) * width, y: (box.maxY - crop.maxY) * height,
                          width: crop.width * width, height: crop.height * height).integral
        guard let result = pixels.cropping(to: rect) else { return nil }
        return UIImage(cgImage: result).pngData()
    }
}

struct SourceReader: View {
    @Environment(MobileWorkspace.self) private var workspace
    @Environment(\.horizontalSizeClass) private var sizeClass
    let saved: Saved
    let source: Source
    let digest: String
    let anchor: Reference?
    @State private var control = ReaderControl()
    @State private var pdf: PDFDocument?
    @State private var failure: String?
    @State private var info = false
    @State private var choosingRegion = false
    @State private var selectionRect: CGRect?
    @State private var drafting: PassageDraft?
    @State private var activeUnit: SourceUnit?
    @State private var askingForPage = false
    @State private var pageInput = ""

    var body: some View {
        GeometryReader { geometry in
            let hasSidebar = sizeClass == .regular && geometry.size.width >= 770
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    if pdf != nil { readerToolbar(showInfo: !hasSidebar) }
                    readingArea
                }
                if hasSidebar {
                    Divider()
                    sidebar.frame(width: 270)
                }
            }
        }
        .background(Theme.paper)
        .task(id: digest) {
            pdf = nil
            failure = nil
            do {
                let data = try await workspace.disk.data(digest)
                guard let document = PDFDocument(data: data), !document.isLocked else {
                    throw Problem.message("The saved PDF could not be opened on this device.")
                }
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
                    .navigationDestination(for: Destination.self) { destination in
                        switch destination {
                        case .record(let id, let ref): RecordRoute(id: id, reference: ref, edit: { _ in })
                        case .snapshot(let saved, let ref): EntryDetail(saved: saved, anchor: ref, isHistory: true, edit: { _ in })
                        case .shelf: EmptyView()
                        }
                    }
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
        if let pdf {
            PDFPane(document: pdf, control: control, anchor: anchor)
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

    private func readerToolbar(showInfo: Bool) -> some View {
        HStack(spacing: 12) {
            Button("Previous page", systemImage: "chevron.left") { control.step(-1) }
                .labelStyle(.iconOnly).disabled(control.page <= 1)
            Menu {
                Button("Go to page…", systemImage: "arrow.right.to.line") {
                    pageInput = String(control.page)
                    askingForPage = true
                }
                if !source.units.isEmpty {
                    ForEach(source.units) { unit in
                        Button(unit.title + " · " + unit.label) { activeUnit = unit; control.jump(unit.first) }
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
                Text("\(control.page) / \(pdf?.pageCount ?? 0)")
                    .font(.subheadline.monospacedDigit()).fixedSize()
            }
            .accessibilityLabel("Page \(control.page) of \(pdf?.pageCount ?? 0)")
            Button("Next page", systemImage: "chevron.right") { control.step(1) }
                .labelStyle(.iconOnly).disabled(control.page >= (pdf?.pageCount ?? 1))
            Spacer(minLength: 4)
            if choosingRegion {
                Button("Cancel") { choosingRegion = false; selectionRect = nil }
            } else {
                Menu {
                    Button("Annotate selected text", systemImage: "highlighter") {
                        drafting = control.passage(from: saved, unit: activeUnit)
                    }.disabled(!control.selection)
                    Button("Select a region", systemImage: "selection.pin.in.out") { choosingRegion = true }
                    Button("Annotate this page", systemImage: "note.text.badge.plus") {
                        drafting = PassageDraft(passage: saved.reference(page: control.page))
                    }
                } label: { Label("Annotate", systemImage: "highlighter").labelStyle(.iconOnly) }
            }
            if showInfo {
                Button("Source details and annotations", systemImage: "sidebar.right") { info = true }
                    .labelStyle(.iconOnly)
            }
        }
        .buttonStyle(.bordered)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.card)
    }

    private var sidebar: some View {
        Page {
            if !source.units.isEmpty {
                SectionTitle("Contents")
                Panel {
                    ForEach(source.units) { unit in
                        Button {
                            activeUnit = unit
                            control.jump(unit.first)
                            info = false
                        } label: { LabeledContent(unit.title, value: unit.label) }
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
                        NavigationLink(value: Destination.record(item.id)) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.title)
                                if let page = mark.passage.page { Subtitle("Page \(page)") }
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
        let view = InitialPagePDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = UIColor(Theme.mist)
        view.document = document
        control.view = view
        context.coordinator.observe(view)
        if let anchor, let number = anchor.page, let page = document.page(at: number - 1) {
            view.afterInitialLayout = { view in
                control.jump(number)
                Self.highlight(anchor, on: page, in: view)
            }
        }
        return view
    }

    private static func highlight(_ anchor: Reference, on page: PDFPage, in view: PDFView) {
        if let area = anchor.region {
            let box = page.bounds(for: .cropBox)
            let rect = CGRect(x: box.minX + area.x * box.width, y: box.minY + area.y * box.height,
                              width: area.width * box.width, height: area.height * box.height)
            let highlight = PDFAnnotation(bounds: rect, forType: .square, withProperties: nil)
            highlight.color = UIColor.systemTeal
            highlight.interiorColor = UIColor.systemTeal.withAlphaComponent(0.15)
            page.addAnnotation(highlight)
            view.go(to: rect, on: page)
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
                        guard let self, let view, let document = view.document else { return }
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
