import PDFKit
import SwiftUI

struct PagePrint: Sendable {
    let image: CGImage
    let height: CGFloat
    let label: String
    let pieces: [PrintedPage.Fragment]

    func closest(to point: CGPoint) -> PrintedPage.Fragment? {
        pieces.first { $0.source.contains(point) } ?? pieces.min {
            abs($0.source.midY - point.y) < abs($1.source.midY - point.y)
        }
    }

    func original(at point: CGPoint) -> CGRect? {
        if let match = pieces.first(where: { $0.box.contains(point) }) { return match.source }
        return pieces.min {
            hypot($0.box.midX - point.x, ($0.box.midY - point.y) * 10) <
            hypot($1.box.midX - point.x, ($1.box.midY - point.y) * 10)
        }?.source
    }
}

actor PaperPrinter {
    struct Request: Equatable {
        let page: Int
        let width: CGFloat
        let textHeight: CGFloat
        let scale: CGFloat
    }

    private let data: Data
    private lazy var document = PDFDocument(data: data)

    init(data: Data) { self.data = data }

    func render(_ request: Request) -> PagePrint? {
        guard !Task.isCancelled, let page = document?.page(at: request.page - 1) else { return nil }
        let crop = page.bounds(for: .cropBox)
        let width = request.width
        guard width > 0, crop.width > 0, crop.height > 0 else { return nil }
        guard let pageRef = page.pageRef, let analysis = PrintedPage(page) else {
            let aspect = page.rotation % 180 == 0 ? crop.height / crop.width : crop.width / crop.height
            let height = min(width * aspect, width * 4)
            let pixels = min(1800, width * request.scale)
            let preview = page.thumbnail(of: CGSize(width: pixels, height: pixels * height / width), for: .cropBox)
            guard let image = preview.cgImage else { return nil }
            return PagePrint(image: image, height: height, label: page.string ?? "", pieces: [])
        }
        let shape = analysis.layout(width: width, textHeight: request.textHeight)
        guard !Task.isCancelled, shape.height > 0, shape.height < 24_000 else { return nil }
        let power = min(request.scale, 15_000 / shape.height, sqrt(6_000_000 / (width * shape.height)))
        let pixels = Int(ceil(width * power)), rows = Int(ceil(shape.height * power))
        guard let output = CGContext(data: nil, width: pixels, height: rows, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        output.setFillColor(gray: 1, alpha: 1)
        output.fill(CGRect(x: 0, y: 0, width: pixels, height: rows))
        output.scaleBy(x: power, y: power)
        for piece in shape.fragments {
            guard !Task.isCancelled else { return nil }
            let box = CGRect(x: piece.box.minX, y: shape.height - piece.box.maxY, width: piece.box.width, height: piece.box.height)
            output.saveGState()
            output.clip(to: box.insetBy(dx: -0.25, dy: -0.25))
            let ratio = piece.box.width / piece.source.width
            output.translateBy(x: box.minX, y: box.minY)
            output.scaleBy(x: ratio, y: ratio)
            output.translateBy(x: -piece.source.minX - crop.minX, y: piece.source.maxY - crop.maxY)
            output.drawPDFPage(pageRef)
            output.restoreGState()
        }
        guard let image = output.makeImage() else { return nil }
        return PagePrint(image: image, height: shape.height, label: page.string ?? "", pieces: shape.fragments)
    }
}

struct ReadingView: UIViewRepresentable {
    let printer: PaperPrinter
    let source: Source
    let control: ReaderControl
    let open: (Int, CGRect?) -> Void
    @Environment(\.displayScale) private var scale
    @AppStorage("readingTextStep") private var step = 0
    @ScaledMetric(relativeTo: .body) private var height: CGFloat = 18
    var textHeight: CGFloat { min(32, max(12, height + CGFloat(step) * 1.75)) }

    func makeUIView(context: Context) -> ReadingScroll {
        let view = ReadingScroll(frame: .zero)
        control.reader = view
        return view
    }

    func updateUIView(_ view: ReadingScroll, context: Context) {
        view.configure(self, scale: scale)
    }

    static func dismantleUIView(_ view: ReadingScroll, coordinator: ()) {
        view.stop()
    }
}

@MainActor
final class ReadingScroll: UIScrollView, UIScrollViewDelegate {
    private final class Leaf: UIView {
        let label = UILabel()
        let picture = UIImageView()
        let spinner = UIActivityIndicatorView(style: .medium)
        var sheet: PagePrint?
        var task: Task<Void, Never>?

        init(label name: String) {
            super.init(frame: .zero)
            label.text = name
            label.font = .preferredFont(forTextStyle: .caption1)
            label.textColor = .secondaryLabel
            label.adjustsFontForContentSizeCategory = true
            addSubview(label)
            addSubview(picture)
            addSubview(spinner)
            spinner.startAnimating()
            picture.isAccessibilityElement = true
            picture.accessibilityHint = "Open the original PDF"
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            label.frame = CGRect(x: 0, y: 6, width: bounds.width, height: 28)
            picture.frame = CGRect(x: 0, y: 40, width: bounds.width, height: max(0, bounds.height - 56))
            spinner.center = CGPoint(x: bounds.midX, y: 90)
        }
    }

    private var config: ReadingView?
    private var leaves = [Int: Leaf]()
    private var column: CGFloat = 0
    private var printScale: CGFloat = 1
    private var textHeight: CGFloat = 0
    private var current = 0
    private var arranging = false
    private var target: CGPoint?
    private let estimate: CGFloat = 1200

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        contentInsetAdjustmentBehavior = .never
        alwaysBounceVertical = true
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    }

    required init?(coder: NSCoder) { nil }

    func configure(_ reading: ReadingView, scale: CGFloat) {
        if config?.printer !== reading.printer || printScale != scale || textHeight != reading.textHeight {
            stop()
            config = reading
            printScale = scale
            textHeight = reading.textHeight
            setNeedsLayout()
        }
    }

    func stop() {
        for leaf in leaves.values {
            leaf.task?.cancel()
            leaf.removeFromSuperview()
        }
        leaves.removeAll()
        current = 0
        config = nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let config, bounds.width > 40, bounds.height > 0, !arranging else { return }
        let width = min(760, bounds.width - 36)
        if column != width || current == 0 {
            let point = config.control.readingPoint
            stop()
            self.config = config
            column = width
            jump(config.control.page, to: point)
        }
    }

    func jump(_ number: Int, to point: CGPoint?) {
        guard !arranging, column > 0, let config, number > 0, number <= config.source.pages else { return }
        target = point
        current = number
        config.control.readingPoint = point
        arrange(offset: 0)
    }

    private func length(_ number: Int) -> CGFloat {
        guard let height = leaves[number]?.sheet?.height else { return estimate }
        return height + 56
    }

    private func top(_ number: Int) -> CGFloat {
        leaves.keys.filter { $0 < number }.reduce(CGFloat(number - 1) * estimate) { $0 + length($1) - estimate }
    }

    private func arrange(offset: CGFloat) {
        guard let config, current > 0 else { return }
        arranging = true
        defer { arranging = false }
        for (number, leaf) in leaves where abs(number - current) > 1 {
            leaf.task?.cancel()
            leaf.removeFromSuperview()
            leaves[number] = nil
        }
        for number in [current, current + 1, current - 1] where number > 0 && number <= config.source.pages && leaves[number] == nil {
            let leaf = Leaf(label: config.source.pageLabel(number))
            addSubview(leaf)
            leaves[number] = leaf
            let request = PaperPrinter.Request(page: number, width: column, textHeight: textHeight, scale: printScale)
            leaf.task = Task { [weak self, weak leaf, printer = config.printer] in
                let result = await printer.render(request)
                guard !Task.isCancelled, let self, let leaf, leaves[number] === leaf else { return }
                let delta = contentOffset.y - top(current)
                leaf.sheet = result
                leaf.spinner.stopAnimating()
                if let result {
                    leaf.picture.image = UIImage(cgImage: result.image)
                    leaf.picture.accessibilityLabel = result.label.nonempty ?? leaf.label.text
                } else {
                    leaf.label.text = "Tap to open page \(number) in the PDF"
                }
                arrange(offset: delta)
            }
        }
        for (number, leaf) in leaves {
            leaf.frame = CGRect(x: (bounds.width - column) / 2, y: top(number), width: column, height: length(number))
        }
        contentSize = CGSize(width: bounds.width, height: top(config.source.pages + 1))
        var y = top(current) + offset
        if let point = target, let sheet = leaves[current]?.sheet {
            if let piece = sheet.closest(to: point) {
                y = top(current) + max(0, piece.box.minY + 40 - 12)
            }
            target = nil
        }
        let destination = min(max(0, contentSize.height - bounds.height), max(0, y))
        if abs(destination - contentOffset.y) > 0.5 { bounds.origin.y = destination }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !arranging, current > 0, let config, isTracking || isDecelerating || isDragging else { return }
        target = nil
        let probe = contentOffset.y + 24
        let number = min(config.source.pages, max(1, Int(probe / estimate) + 1))
        let start = leaves[current]?.frame.contains(CGPoint(x: bounds.midX, y: probe)) == true ? current : number
        var visible = start
        while visible > 1 && top(visible) > probe { visible -= 1 }
        while visible < config.source.pages && top(visible + 1) <= probe { visible += 1 }
        let delta = contentOffset.y - top(visible)
        if visible != current {
            current = visible
            config.control.page = visible
            arrange(offset: delta)
        }
        let piece = leaves[current]?.sheet?.pieces.first { $0.box.maxY >= delta - 40 }
        config.control.readingPoint = delta > 40 ? piece.map { CGPoint(x: $0.source.midX, y: $0.source.midY) } : nil
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        for (number, leaf) in leaves where leaf.frame.contains(tap.location(in: self)) {
            let point = tap.location(in: leaf.picture)
            config?.open(number, leaf.sheet?.original(at: point))
            return
        }
    }
}


struct ReadingSizeControls: View {
    @AppStorage("readingTextStep") private var step = 0

    var body: some View {
        ControlGroup {
            Button("Smaller text", systemImage: "textformat.size.smaller") { step -= 1 }.disabled(step <= -2)
            Button("Reset size", systemImage: "arrow.counterclockwise") { step = 0 }.disabled(step == 0)
            Button("Larger text", systemImage: "textformat.size.larger") { step += 1 }.disabled(step >= 5)
        }
    }
}
