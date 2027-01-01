import PDFKit
import SwiftUI
import Vision

enum ReaderTool: String, CaseIterable {
    case text = "Text", box = "Rectangle", lasso = "Freehand"
    var symbol: String {
        switch self {
        case .text: return "text.cursor"
        case .box: return "rectangle.dashed"
        case .lasso: return "lasso"
        }
    }
}

enum ReadingFit: String, CaseIterable {
    case automatic = "Automatic", page = "Fit page", width = "Fit width"

    func scale(in pane: CGSize, paper: CGSize) -> CGFloat {
        let width = (pane.width - 22) / paper.width
        let height = (pane.height - 20) / paper.height
        let limit: CGFloat = switch self {
        case .automatic: max(1.22, height)
        case .width: width
        case .page: height
        }
        return min(6, max(0.12, min(width, limit)))
    }
}

struct PageSelection: Equatable {
    var page: Int
    var region: SelectionRegion?
    var quote: String
    var image: Data?
}

enum PageOCR {
    static func recognize(_ data: Data) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(data: data).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}

struct ReadingViewport {
    let page: Int
    let point: CGPoint
    let fit: ReadingFit?
    let scale: CGFloat
    let continuous: Bool
}

@MainActor
final class ReaderController: NSObject, ObservableObject, PDFNavigation, @preconcurrency PDFViewDelegate {
    private struct Position {
        let page: Int
        let point: CGPoint
    }

    @Published private var history = PDFHistory<Position>()
    @Published var document: PDFDocument?
    @Published var page = 1
    @Published var selection: PageSelection?
    @Published private(set) var focusedPassage: Reference?
    @Published var tool = ReaderTool.text
    @Published var error: String?
    @Published var searchStatus = ""
    @Published var zoom = 100
    @Published var continuous = true {
        didSet { if oldValue != continuous { layoutReady(force: true) } }
    }
    @Published private(set) var fit: ReadingFit? = .automatic
    weak var view: CapturePDF?
    var onDoubleClick: ((Int, Double, Double) -> Void)?
    var onPoint: ((Int, CGPoint) -> Void)?
    private var pending: Reference?
    private var marks: [(PDFPage, PDFAnnotation)] = []
    private var focus: (PDFPage, PDFAnnotation)?
    private var found: PDFSelection?
    private var lastQuery = ""
    private var jump: Int?
    private var fittedSize = CGSize.zero
    private var arranging = false
    private var manualScale: CGFloat?
    private var resuming: ReadingViewport?

    func load(_ data: Data, page number: Int = 1, anchor: Reference? = nil, viewport: ReadingViewport? = nil) {
        guard let pdf = PDFDocument(data: data), !pdf.isLocked, pdf.pageCount > 0 else {
            error = "This PDF is locked or can’t be opened. Attach an unlocked copy to continue."
            return
        }
        history = PDFHistory()
        found = nil
        focus = nil
        focusedPassage = nil
        marks = []
        selection = nil
        error = nil
        resuming = viewport
        if let viewport {
            fit = viewport.fit
            manualScale = viewport.fit == nil ? viewport.scale : nil
            continuous = viewport.continuous
        }
        jump = min(max(1, viewport?.page ?? number), pdf.pageCount)
        pending = anchor
        document = pdf
    }

    func connect(_ pdf: CapturePDF) {
        guard view !== pdf else { return }
        if let view { disconnect(view) }
        if document != nil && jump == nil { jump = page }
        fittedSize = .zero
        view = pdf
        pdf.reader = self
        pdf.delegate = self
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(pageChanged), name: .PDFViewPageChanged, object: pdf)
        center.addObserver(self, selector: #selector(zoomChanged), name: .PDFViewScaleChanged, object: pdf)
        center.addObserver(self, selector: #selector(selectionChanged), name: .PDFViewSelectionChanged, object: pdf)
    }

    func layoutReady(force: Bool = false) {
        guard !arranging, let view, view.window != nil, let document, view.document === document else { return }
        let pane = view.bounds.size
        guard pane.width > 40, pane.height > 40,
              force || jump != nil || fittedSize != pane else { return }
        let number = min(max(1, jump ?? page), document.pageCount)
        func size(_ index: Int) -> CGSize? {
            guard let pdf = document.page(at: index) else { return nil }
            let box = pdf.bounds(for: .cropBox).applying(pdf.readingTransform)
            return box.width > 0 && box.height > 0 ? box.size : nil
        }
        guard let paper = size(number - 1) else { return }
        let mode: PDFDisplayMode = continuous ? .singlePageContinuous : .singlePage
        let reveal = jump != nil || mode != view.displayMode
        arranging = true
        defer { arranging = false }
        jump = nil
        fittedSize = pane
        view.autoScales = false
        if view.displayMode != mode { view.displayMode = mode }
        let scale = manualScale ?? (fit ?? .automatic).scale(in: pane, paper: paper)
        if abs(view.scaleFactor - scale) > 0.0001 { view.scaleFactor = scale }
        if reveal { go(number) }
        if let pending { show(pending); self.pending = nil }
        if let resuming, resuming.page == page, let sheet = document.page(at: page - 1) {
            view.go(to: PDFDestination(page: sheet, at: resuming.point))
        }
        resuming = nil
    }

    func disconnect(_ pdf: CapturePDF) {
        NotificationCenter.default.removeObserver(self, name: nil, object: pdf)
        if pdf === view {
            view = nil
        }
    }

    func pdfViewWillClick(onLink sender: PDFView, with url: URL) {
        if ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil { NSWorkspace.shared.open(url) }
    }

    @objc private func pageChanged() {
        guard jump == nil, !arranging, let view, let document = view.document, let current = view.currentPage else { return }
        let number = document.index(for: current) + 1
        if number > 0 && number <= document.pageCount && page != number { page = number }
    }

    @objc private func selectionChanged() {
        guard tool == .text, let selected = view?.currentSelection, let doc = view?.document,
              let first = selected.pages.first, let value = selected.quote(on: first) else {
            if tool == .text { selection = nil }
            return
        }
        clearHighlight()
        let number = doc.index(for: first) + 1
        page = number
        selection = PageSelection(page: number, region: .capture(page: first, crop: selected.bounds(for: first)), quote: value)
    }

    @objc private func zoomChanged() {
        guard let value = view?.scaleFactor, value.isFinite, value >= 0, value < 500 else { return }
        let percent = Int((100 * value).rounded())
        if zoom != percent { zoom = percent }
    }

    func capture(_ points: [CGPoint], in pdf: PDFPage) {
        guard let doc = view?.document, points.count >= 2 else { return }
        clearHighlight()
        let path = CGMutablePath()
        path.addLines(between: points)
        guard let area = SelectionRegion.capture(page: pdf, crop: path.boundingBoxOfPath, outline: tool == .lasso ? points : []) else { return }
        let number = doc.index(for: pdf) + 1
        do {
            let bytes = try area.png(from: pdf)
            let text = area.outline.isEmpty ? pdf.selection(for: area.rect(in: pdf))?.string?.pdfReadingText?.trimmed ?? "" : ""
            let pick = PageSelection(page: number, region: area, quote: text, image: bytes)
            page = number
            selection = pick
            highlight(area, on: pdf)
            if text.isEmpty {
                Task {
                    guard let read = try? await Task.detached(priority: .userInitiated, operation: { try PageOCR.recognize(bytes) }).value,
                          selection == pick, !read.isEmpty else { return }
                    selection?.quote = "[OCR] " + read
                }
            }
        } catch { self.error = error.localizedDescription }
    }

    var canGoBack: Bool { history.canGoBack }
    var canGoForward: Bool { history.canGoForward }

    private var position: Position? {
        guard let view, let sheet = view.document?.page(at: page - 1) else { return nil }
        let top = CGPoint(x: view.bounds.minX, y: view.isFlipped ? view.bounds.minY : view.bounds.maxY)
        return Position(page: page, point: view.convert(top, to: sheet))
    }

    var viewport: ReadingViewport? {
        guard let view, view.document === document, jump == nil, let position else { return nil }
        return ReadingViewport(page: position.page, point: position.point, fit: fit, scale: view.scaleFactor,
                               continuous: continuous)
    }

    func back() {
        if let position, let target = history.back(from: position) { restore(target) }
    }

    func forward() {
        if let position, let target = history.forward(from: position) { restore(target) }
    }

    private func restore(_ target: Position) {
        guard let view, let sheet = view.document?.page(at: target.page - 1) else { return }
        arranging = true
        defer { arranging = false }
        view.clearSelection()
        clearHighlight()
        view.go(to: PDFDestination(page: sheet, at: target.point))
        page = target.page
    }

    func visit(_ target: PDFPage?, display: () -> Void) {
        guard !arranging, jump == nil, let target, let document, target.document === document,
              let position else { display(); return }
        history.leave(position)
        arranging = true
        defer { arranging = false }
        display()
        page = document.index(for: target) + 1
    }

    func go(_ number: Int) {
        guard let view, let doc = view.document else { jump = number; return }
        let clamped = min(max(1, number), doc.pageCount)
        guard let target = doc.page(at: clamped - 1) else { return }
        view.go(to: PDFDestination(page: target, at: target.pageRect(fromTopLeft: .zero).origin))
        page = clamped
    }

    func choose(_ mode: ReadingFit) {
        manualScale = nil
        fit = mode
        layoutReady(force: true)
    }

    func changeZoom(increase: Bool) {
        guard let view else { return }
        if increase { view.zoomIn(nil) } else { view.zoomOut(nil) }
        keepZoom()
    }

    func keepZoom() {
        manualScale = view?.scaleFactor
        fit = nil
    }

    func find(_ query: String, backwards: Bool = false) {
        guard let query = query.nonempty, let doc = document, let view else { return }
        if query != lastQuery { found = nil; lastQuery = query }
        let options: NSString.CompareOptions = backwards ? [.caseInsensitive, .backwards] : .caseInsensitive
        let next = doc.findString(query, fromSelection: found, withOptions: options)
        found = next ?? doc.findString(query, fromSelection: nil, withOptions: options)
        searchStatus = found == nil ? "No match" : (next == nil ? "Wrapped" : "")
        if let found {
            visit(found.pages.first) {
                view.setCurrentSelection(found, animate: false)
                view.go(to: found)
            }
        }
    }

    func show(_ ref: Reference) {
        guard let number = ref.page else { return }
        guard let view, view.document === document, let doc = document,
              number > 0, number <= doc.pageCount, let pdf = doc.page(at: number - 1) else {
            pending = ref
            return
        }
        clearHighlight()
        selection = nil
        view.clearSelection()
        go(number)
        if let region = ref.region {
            focusedPassage = ref
            highlight(region, on: pdf)
        }
        else if let quote = ref.quote.nonempty, let text = pdf.string {
            if let range = NamedStatement.passage(quote, in: text),
               let match = pdf.selection(for: NSRange(range, in: text)) {
                view.setCurrentSelection(match, animate: false)
                view.go(to: match)
            }
        }
    }

    func point(_ page: Int, x: Double, y: Double) {
        guard page > 0, let doc = document, page <= doc.pageCount, let pdf = doc.page(at: page - 1), let view else { return }
        self.page = page
        let box = pdf.bounds(for: .cropBox)
        let rect = CGRect(x: box.minX + x - 4, y: box.maxY - y - 3, width: 65, height: 14)
        view.go(to: rect, on: pdf)
        if let area = SelectionRegion.capture(page: pdf, crop: rect) { highlight(area, on: pdf) }
    }

    func updateMarks(_ refs: [Reference]) {
        guard let document else { return }
        for (page, annotation) in marks { page.removeAnnotation(annotation) }
        marks = []
        for ref in refs {
            guard let number = ref.page, number > 0, number <= document.pageCount,
                  let page = document.page(at: number - 1), let region = ref.region else { continue }
            let annotation = makeAnnotation(region, on: page, color: .systemOrange)
            page.addAnnotation(annotation)
            marks.append((page, annotation))
        }
    }

    private func makeAnnotation(_ region: SelectionRegion, on page: PDFPage, color: NSColor) -> PDFAnnotation {
        let rect = region.rect(in: page)
        let mark = PDFAnnotation(bounds: rect, forType: .square, withProperties: nil)
        mark.color = color.withAlphaComponent(0.74)
        mark.interiorColor = color.withAlphaComponent(0.12)
        mark.shouldPrint = false
        return mark
    }

    func clearHighlight() {
        if let (page, annotation) = focus {
            page.removeAnnotation(annotation)
            focus = nil
        }
        if focusedPassage != nil { focusedPassage = nil }
    }

    private func highlight(_ region: SelectionRegion, on page: PDFPage) {
        if let previous = focus { previous.0.removeAnnotation(previous.1) }
        let annotation = makeAnnotation(region, on: page, color: .systemTeal)
        page.addAnnotation(annotation)
        focus = (page, annotation)
        view?.go(to: annotation.bounds.insetBy(dx: -10, dy: -20), on: page)
    }
}

private struct PDFStatementCard: View {
    let preview: ReferencePreview
    let image: NSImage

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(preview.source, systemImage: "text.quote").font(.callout.weight(.medium)).foregroundStyle(Color.jade)
            ReferenceImage(image: image, text: preview.text)
        }.padding(13)
    }
}

final class CapturePDF: SinglePagePDFView {
    weak var reader: ReaderController?
    var passageAction: ((PassageAction) -> Void)?

    private let hover = ReferenceHover()
    private weak var hovered: PDFAnnotation?
    private var monitor: Any?

    private func trackLink(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard event.type == .mouseMoved, event.window === window, reader?.tool == .text,
              visibleRect.contains(point), let page = page(for: point, nearest: false),
              let link = page.annotation(at: convert(point, to: page)),
              link.action is PDFActionGoTo || link.destination != nil else {
            leaveLink()
            return
        }
        guard hovered !== link else { return }
        hovered = link
        let rect = convert(link.bounds, from: page)
        hover.show(at: rect, in: self) { [weak self, weak link] () -> PDFStatementCard? in
            guard let self, let link, self.hovered === link, self.document === link.page?.document,
                  let preview = ReferencePreview.linkedStatement(link),
                  let bytes = preview.image, let image = NSImage(data: bytes) else { return nil }
            return PDFStatementCard(preview: preview, image: image)
        }
    }

    private func leaveLink() {
        guard hovered != nil else { return }
        hovered = nil
        hover.leave()
    }

    override func go(to destination: PDFDestination) {
        hovered = nil
        hover.close()
        guard let reader else { super.go(to: destination); return }
        reader.visit(destination.page) { super.go(to: destination) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let pick = reader?.selection, let passageAction else { return super.menu(for: event) }
        return PassageAction.menu(copy: pick.quote, apply: passageAction)
    }

    private var points: [CGPoint] = []
    private var startPage: PDFPage?
    private let stroke = CAShapeLayer()

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        guard window != nil else {
            hover.close()
            hovered = nil
            reader?.disconnect(self)
            return
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .scrollWheel, .leftMouseDown]) { [weak self] event in
            self?.trackLink(event)
            return event
        }
        reader?.connect(self)
        DispatchQueue.main.async { [weak self] in self?.reader?.layoutReady() }
    }

    override func layout() {
        super.layout()
        if bounds.width > 10 { DispatchQueue.main.async { [weak self] in self?.reader?.layoutReady() } }
    }

    override func magnify(with event: NSEvent) {
        super.magnify(with: event)
        reader?.keepZoom()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let reader, reader.tool != .text, bounds.contains(convert(point, from: superview)) { return self }
        return super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let reader, let page = page(for: point, nearest: false), let document else { super.mouseDown(with: event); return }
        if reader.tool == .text {
            let number = document.index(for: page) + 1
            reader.page = number
            let location = convert(point, to: page)
            if event.clickCount == 2 && reader.onDoubleClick != nil {
                let box = page.bounds(for: .cropBox)
                reader.onDoubleClick?(number, location.x - box.minX, box.maxY - location.y)
                return
            }
            reader.onPoint?(number, location)
            super.mouseDown(with: event)
            return
        }
        startPage = page
        points = [point]
        stroke.strokeColor = NSColor.systemTeal.cgColor
        stroke.fillColor = NSColor.systemTeal.withAlphaComponent(0.13).cgColor
        stroke.lineWidth = 1.5
        stroke.lineDashPattern = [4, 2]
        stroke.frame = bounds
        layer?.addSublayer(stroke)
    }

    override func mouseDragged(with event: NSEvent) {
        guard startPage != nil, let first = points.first else { super.mouseDragged(with: event); return }
        let next = convert(event.locationInWindow, from: nil)
        if reader?.tool == .lasso {
            if points.count < 4000 { points.append(next) }
            let path = CGMutablePath()
            path.addLines(between: points)
            stroke.path = path
        } else {
            points = [first, next]
            stroke.path = CGPath(rect: CGRect(x: first.x, y: first.y, width: next.x - first.x, height: next.y - first.y).standardized, transform: nil)
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let startPage else { super.mouseUp(with: event); return }
        stroke.removeFromSuperlayer()
        stroke.path = nil
        reader?.capture(points.map { convert($0, to: startPage) }, in: startPage)
        points.removeAll()
        self.startPage = nil
    }
}

struct PDFSurface: View {
    @ObservedObject var reader: ReaderController
    var passageAction: ((PassageAction) -> Void)?

    var body: some View {
        PDFCanvas(reader: reader, passageAction: passageAction)
            .modifier(PDFPaperStyle())
    }
}

private struct PDFCanvas: NSViewRepresentable {
    @ObservedObject var reader: ReaderController
    var passageAction: ((PassageAction) -> Void)?

    func makeNSView(context: Context) -> CapturePDF {
        let view = CapturePDF()
        view.wantsLayer = true
        view.displayBox = .cropBox
        view.displayDirection = .vertical
        view.displayMode = .singlePageContinuous
        view.backgroundColor = NSColor(white: 0.92, alpha: 1)
        view.minScaleFactor = 0.12
        view.maxScaleFactor = 8
        view.displaysAsBook = false
        view.reader = reader
        return view
    }

    func updateNSView(_ view: CapturePDF, context: Context) {
        view.passageAction = passageAction
        if view.document !== reader.document {
            view.document = reader.document
            DispatchQueue.main.async { reader.layoutReady() }
        }
    }

    static func dismantleNSView(_ view: CapturePDF, coordinator: Void) { view.passageAction = nil; view.reader?.disconnect(view) }
}

struct ReadOnlyPDF: View {
    var library: Library
    var digest: String
    var page = 1
    var anchor: Reference?
    @StateObject private var reader = ReaderController()
    var body: some View {
        VStack(spacing: 0) {
            PDFSurface(reader: reader).task(id: digest) {
                do {
                    let data = try await Task.detached { try library.vault.data(digest) }.value
                    if anchor != nil { reader.continuous = false }
                    reader.load(data, page: page, anchor: anchor)
                } catch { reader.error = error.localizedDescription }
            }.overlay { if let error = reader.error { Text(error).tableSurface() } }
            if anchor != nil, reader.document != nil {
                Divider()
                HStack {
                    if reader.canGoBack {
                        Glyph("Back in PDF", "arrow.uturn.backward", action: reader.back)
                    }
                    PDFControls(reader: reader).controlSize(.small)
                    if let anchor, let page = anchor.page, reader.page != page {
                        Glyph("Return to citation", "bookmark") { reader.show(anchor) }
                    }
                }.padding(.vertical, 4)
            }
        }
    }
}
