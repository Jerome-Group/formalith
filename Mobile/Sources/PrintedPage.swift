import Foundation
import PDFKit

struct PrintedPage: Sendable {
    struct Band: Sendable {
        var frame: CGRect
        var breaks: [CGFloat]
        var prose: Bool
    }

    struct Fragment: Sendable {
        let source: CGRect
        let box: CGRect
    }

    let size: CGSize
    let ink: CGRect
    let bands: [Band]
    let bodyHeight: CGFloat

    init?(_ page: PDFPage) {
        let crop = page.bounds(for: .cropBox)
        guard let pdf = page.pageRef, page.rotation == 0, crop.width > 10, crop.height > 10,
            crop.width <= 1600, crop.height <= 2000, let text = page.string, text.utf16.count < 60_000,
            text.utf16.count == page.numberOfCharacters
        else { return nil }
        size = crop.size
        let scale: CGFloat = 2
        let width = Int(ceil(crop.width * scale))
        let height = Int(ceil(crop.height * scale))
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
            let pixels = context.data?.assumingMemoryBound(to: UInt8.self)
        else { return nil }
        defer { withExtendedLifetime(context) {} }
        context.setFillColor(gray: 1, alpha: 1)
        let area = CGRect(x: 0, y: 0, width: width, height: height)
        context.fill(area)
        context.translateBy(x: 0, y: CGFloat(height) - crop.height * scale)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -crop.minX, y: -crop.minY)
        context.drawPDFPage(pdf)

        var starts = [Int](repeating: width, count: height)
        var ends = [Int](repeating: 0, count: height)
        var rows: [Range<Int>] = []
        for y in 0..<height {
            let start = y * width
            let line = UnsafeBufferPointer(start: pixels.advanced(by: start), count: width)
            guard let left = line.firstIndex(where: { $0 < 242 }),
                let right = line.lastIndex(where: { $0 < 242 })
            else { continue }
            starts[y] = left
            ends[y] = right + 1
            if let old = rows.last, y == old.upperBound {
                rows[rows.count - 1] = old.lowerBound..<(y + 1)
            } else {
                rows.append(y..<(y + 1))
            }
        }
        guard rows.count >= 3, rows.count <= 300,
            let left = starts.min(), let right = ends.max(), right > left
        else { return nil }
        let heights = rows.map(\.count).filter { (8...46).contains($0) }.sorted()
        guard heights.count >= 3 else { return nil }
        let typical = heights[heights.count / 2]
        bodyHeight = CGFloat(typical) / scale
        var joined: [Range<Int>] = []
        for (index, range) in rows.enumerated() {
            var band = range
            while let above = joined.last, band.lowerBound - above.upperBound < typical / 2 {
                let before = band.lowerBound - above.upperBound
                let after = index + 1 < rows.count ? rows[index + 1].lowerBound - band.upperBound : Int.max
                guard above.count < typical * 45 / 100 || (band.count < typical * 45 / 100 && before <= after) else { break }
                band = above.lowerBound..<band.upperBound
                joined.removeLast()
            }
            joined.append(band)
        }
        rows = joined
        guard let first = rows.first?.lowerBound, let bottom = rows.last?.upperBound else { return nil }
        ink = CGRect(
            x: CGFloat(left) / scale, y: CGFloat(first) / scale,
            width: CGFloat(right - left) / scale, height: CGFloat(bottom - first) / scale)
        var spaces = [[Int]](repeating: [], count: height)
        for (index, character) in text.utf16.enumerated() where character == 32 {
            let rect = page.characterBounds(at: index)
            guard rect.midX >= crop.minX, rect.midX <= crop.maxX, rect.midY < crop.maxY,
                rect.midY >= crop.minY, rect.width > 0
            else { continue }
            let y = Int((crop.maxY - rect.midY) * scale)
            if y < height { spaces[y].append(Int((rect.midX - crop.minX) * scale)) }
        }
        var collected = [Band]()
        var centralGutters = 0
        for range in rows {
            guard let x0 = starts[range].min(), let x1 = ends[range].max() else { return nil }
            let frame = CGRect(
                x: CGFloat(x0) / scale, y: CGFloat(range.lowerBound) / scale,
                width: CGFloat(x1 - x0) / scale, height: CGFloat(range.count) / scale)
            var breaks = [CGFloat]()
            var gutter = false
            var wideWords = 0
            if range.count <= typical * 22 / 10 {
                let cuts = spaces[max(0, range.lowerBound - 2)..<min(height, range.upperBound + 2)].flatMap { $0 }
                var column = x0
                func blank(_ n: Int) -> Bool {
                    range.allSatisfy { pixels[$0 * width + n] >= 248 }
                }
                var b = x0
                while b < x1 {
                    if !blank(b) {
                        b += 1
                        continue
                    }
                    let a = b
                    while b < x1 && blank(b) { b += 1 }
                    guard a > column, b < x1, b - a >= max(4, typical / 5) else { continue }
                    let space = cuts.contains { $0 >= a - typical / 4 && $0 <= b + typical / 4 }
                    guard space || b - a >= typical * 4 / 10 else { continue }
                    if b - a >= typical * 4 && a < x0 + (x1 - x0) / 2 {
                        gutter = true
                    }
                    let middle = (left + right) / 2
                    if a < middle && b > middle && b - a > typical { centralGutters += 1 }
                    if a - column > typical * 17 / 10 { wideWords += 1 }
                    breaks.append(CGFloat(a + b) / (scale * 2))
                    column = b
                }
                if x1 - column > typical * 17 / 10 { wideWords += 1 }
            }
            let prose = !gutter && wideWords >= 1 && !breaks.isEmpty && frame.minX - ink.minX < ink.width * 0.24
            let space = collected.last.map { frame.minY - $0.frame.maxY } ?? .infinity
            if !prose, let prior = collected.last, !prior.prose, space < bodyHeight * 0.65,
                frame.width < ink.width / 2 || prior.frame.width < ink.width / 2
            {
                collected[collected.count - 1].frame = prior.frame.union(frame)
            } else {
                collected.append(Band(frame: frame, breaks: breaks, prose: prose))
            }
        }
        guard centralGutters * 5 < rows.count, collected.filter(\.prose).count >= 3 else { return nil }
        bands = collected
    }

    func layout(width: CGFloat, textHeight: CGFloat) -> (fragments: [Fragment], height: CGFloat) {
        let scale = min(2.6, max(0.8, textHeight / bodyHeight))
        let flush = width / scale
        let lineGap = textHeight * 0.54
        var result = [Fragment]()
        var top: CGFloat = 0
        var left: CGFloat = 0
        var floor: CGFloat = 0
        var last: Band?
        for band in bands {
            let frame = band.frame
            let gap = last.map { (frame.minY - $0.frame.maxY) * scale } ?? 0
            let continues =
                last.map {
                    $0.prose && band.prose && frame.minX < $0.frame.minX + bodyHeight * 2
                        && $0.frame.maxX > ink.maxX - bodyHeight * 1.6 && gap < textHeight * 0.6
                        && abs($0.frame.height - frame.height) < bodyHeight * 0.5
                } ?? false
            if continues {
                left += textHeight * 0.5
            } else {
                top = floor + (last == nil ? 0 : min(textHeight * 1.5, max(gap, lineGap)))
                left = 0
            }
            last = band
            if !band.prose || (left == 0 && frame.width <= flush) {
                let factor = min(scale, width / frame.width)
                let available = width - frame.width * factor
                let margin = frame.minX - ink.minX
                let x = band.prose ? min(available, margin * factor) : available * margin / max(1, ink.width - frame.width)
                let placed = CGRect(x: x, y: top, width: frame.width * factor, height: frame.height * factor)
                result.append(.init(source: frame, box: placed))
                left = placed.maxX
                floor = placed.maxY
                continue
            }
            var start = frame.minX
            let boundaries = band.breaks + [frame.maxX]
            while start < frame.maxX {
                let limit = start + (width - left) / scale
                let fit = boundaries.last { $0 > start && $0 <= limit }
                if fit == nil && left > 0 {
                    top = floor + lineGap
                    left = 0
                    continue
                }
                let end = fit ?? boundaries.first { $0 > start } ?? frame.maxX
                let part = CGRect(x: start, y: frame.minY, width: end - start, height: frame.height)
                let ratio = min(scale, width / part.width)
                let placed = CGRect(x: left, y: top, width: part.width * ratio, height: part.height * ratio)
                result.append(.init(source: part, box: placed))
                floor = max(floor, placed.maxY)
                start = end
                if end < frame.maxX {
                    top = floor + lineGap
                    left = 0
                } else {
                    left = placed.maxX
                }
            }
        }
        return (result, ceil(floor))
    }
}
