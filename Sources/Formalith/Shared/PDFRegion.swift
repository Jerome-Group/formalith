import ImageIO
import PDFKit
import UniformTypeIdentifiers

extension String {
    // PDFKit represents embedded images as object replacement characters. Keep UTF-16
    // offsets stable for PDF selections that contain both a formula and an image.
    var pdfReadingText: String? {
        guard contains(where: { !$0.isWhitespace && $0 != "\u{fffc}" }) else { return nil }
        return contains("\u{fffc}") ? replacingOccurrences(of: "\u{fffc}", with: " ") : self
    }
}

extension PDFSelection {
    func quote(on page: PDFPage) -> String? {
        guard pages.count > 1 else { return string?.pdfReadingText?.nonempty }
        return selectionsByLine().filter { $0.pages.first === page }
            .compactMap { $0.string?.pdfReadingText?.nonempty }.joined(separator: "\n").nonempty
    }
}

extension PDFPage {
    var readingTransform: CGAffineTransform {
        switch (rotation % 360 + 360) % 360 {
        case 90: return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 0)
        case 180: return CGAffineTransform(scaleX: -1, y: -1)
        case 270: return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0)
        default: return .identity
        }
    }

    func pageRect(fromTopLeft rect: CGRect) -> CGRect {
        let transform = readingTransform
        let visible = bounds(for: .cropBox).applying(transform)
        return CGRect(x: visible.minX + rect.minX, y: visible.maxY - rect.maxY,
                      width: rect.width, height: rect.height).applying(transform.inverted())
    }
}

extension SelectionRegion {
    func rect(in page: PDFPage) -> CGRect {
        let box = page.bounds(for: .cropBox)
        return CGRect(x: box.minX + x * box.width, y: box.minY + y * box.height,
                      width: width * box.width, height: height * box.height)
    }

    static func capture(page: PDFPage, crop: CGRect, outline: [CGPoint] = []) -> Self? {
        let box = page.bounds(for: .cropBox)
        let area = crop.standardized.intersection(box)
        guard box.width > 0, box.height > 0, area.width > 0, area.height > 0, !area.isNull else { return nil }
        let points = outline.map { point in
            Point(x: min(1, max(0, (point.x - box.minX) / box.width)), y: min(1, max(0, (point.y - box.minY) / box.height)))
        }
        return Self(x: (area.minX - box.minX) / box.width, y: (area.minY - box.minY) / box.height,
                    width: area.width / box.width, height: area.height / box.height, outline: points)
    }

    func png(from page: PDFPage) throws -> Data {
        let area = rect(in: page)
        let transform = page.readingTransform
        let frame = area.applying(transform)
        let scale = min(3.0, 1850 / max(frame.width, frame.height))
        guard area.width.isFinite, area.height.isFinite, area.width >= 1, area.height >= 1, scale > 0,
              let ref = page.pageRef,
              let context = CGContext(data: nil, width: Int(ceil(frame.width * scale)), height: Int(ceil(frame.height * scale)),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw Problem.message("Select a larger region on a single page.")
        }
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -frame.minX, y: -frame.minY)
        context.concatenate(transform)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(area)
        if outline.count >= 3 {
            let bounds = page.bounds(for: .cropBox)
            context.addLines(between: outline.map { CGPoint(x: bounds.minX + $0.x * bounds.width, y: bounds.minY + $0.y * bounds.height) })
            context.closePath()
            context.clip()
        }
        context.drawPDFPage(ref)
        let bytes = NSMutableData()
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil) else {
            throw Problem.message("Couldn’t capture this region.")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw Problem.message("Couldn’t encode this region.") }
        return bytes as Data
    }
}
