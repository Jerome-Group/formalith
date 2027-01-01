import PDFKit
import SwiftUI

/// A read-only image of one page of a numbered exercise. The saved PDF and
/// its revision remain the source of truth, including diagrams and notation.
struct ExerciseReading: Codable, Sendable {
    let reference: Reference
    let png: Data

    private static func index(_ title: String) -> Int? {
        guard let match = title.wholeMatch(of: #/(?i)\s*(?:question|problem|exercise|q)[. \t]+(\d+)[.:\s]*/#) else { return nil }
        return Int(match.1)
    }

    private static let footer = #/(?im)^[ \t]*(?:(?:questions?|problems?)(?:[ \t]+\d+)?[ \t]+continues?[ \t]+on[ \t]+(?:the[ \t]+)?next[ \t]+page|end[ \t]+of[ \t]+(?:paper|(?:question|problem)[ \t]+\d+)|(?:[0-9]+[ \t]+)?see[ \t]+next[ \t]+page|matric(?:ulation|\.)?[ \t]+(?:no\.?|number)\b)[^\r\n]{0,40}$/#
    private static let header = #/(?m)^[ \t]*[A-Z]{2,6}\d{3,5}[A-Z]?(?:[ \t]+\([^\n\r]{1,65}\))?[ \t]*$/#
    private static let printedNumber = #/(?im)^[ \t]*(?:page[ \t]+)?(\d{1,4})[ \t]*$/#

    static func writingSpace(_ page: PDFPage) -> Bool {
        guard let text = page.string, text.utf8.count < 250,
              text.replacing(footer, with: "").replacing(header, with: "").replacing(printedNumber, with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let area = page.bounds(for: .cropBox)
        let interior = area.insetBy(dx: 0, dy: area.height * 0.12)
        return inkBounds(on: page, in: interior) == nil
    }

    static func region(_ page: PDFPage, number: Int, unit: SourceUnit, units: [SourceUnit],
                       printedKey: Bool = false) -> SelectionRegion? {
        guard page.rotation == 0, let target = index(unit.title), let text = page.string,
              text.utf8.count < 128_000, number >= unit.first, number <= unit.last else { return nil }
        let area = page.bounds(for: .cropBox)
        let question = #/(?im)^[ \t]*(?:question|problem|exercise|q)[. \t]+(\d+)\b(?![ \t]+(?:continues?|continued|cont\b)|\.\d)/#
        let solution = #/(?im)^[ \t]*(?:(?:suggested|worked|model|final)[ \t]+)?(?:solutions?|answers?|marking scheme)\b[ \t]*(?=[:.]|$)/#
        func top(_ range: Range<String.Index>) -> CGFloat? {
            guard let selection = page.selection(for: NSRange(range, in: text)) else { return nil }
            let box = selection.bounds(for: page)
            guard !box.isEmpty, area.intersects(box) else { return nil }
            return box.maxY
        }
        var upper = area.maxY
        var lower = area.minY
        let headings = text.matches(of: question)
        if number == unit.first {
            let starts = headings.filter { Int($0.1) == target }
            guard starts.count == 1, let start = starts.first, let y = top(start.range) else { return nil }
            upper = min(area.maxY, y + 5)
        }
        if number > unit.first {
            for line in text.matches(of: header) {
                if let y = top(line.range), y > area.maxY - area.height * 0.12,
                   let box = page.selection(for: NSRange(line.range, in: text))?.bounds(for: page) {
                    upper = min(upper, box.minY - 2)
                }
            }
        }
        for marker in text.matches(of: footer) {
            if let y = top(marker.range),
               y < area.minY + area.height * 0.19 || String(marker.output).trimmed.lowercased() == "end of paper" {
                let form = marker.output.localizedCaseInsensitiveContains("matric")
                lower = max(lower, y + (form ? 14 : 2))
            }
        }
        for marker in text.matches(of: #/(?im)\b(?:see|(?:question|problem)\s+\d+\s+continues?\s+on(?:\s+the)?)[ \t]+next[ \t]+page\.?[ \t]*$/#) {
            if let y = top(marker.range), y < area.minY + area.height * 0.14 {
                lower = max(lower, y + 3)
            }
        }
        for label in text.matches(of: printedNumber) where Int(label.1) == number {
            guard text[label.range.upperBound...].allSatisfy(\.isWhitespace),
                  let box = page.selection(for: NSRange(label.range, in: text))?.bounds(for: page),
                  abs(box.midX - area.midX) < area.width * 0.05,
                  box.maxY < area.minY + area.height * 0.2 else { continue }
            lower = max(lower, box.maxY + 2)
        }
        // Require an identified stop on a shared sheet. Header text that
        // cannot be located is not a license to include a second question.
        let others = units.filter { $0.id != unit.id && $0.first == number && index($0.title).map { $0 > target } == true }
        var next: Int?
        for heading in headings {
            guard let label = Int(heading.1), label != target, let y = top(heading.range) else { continue }
            if y > upper { continue }
            guard y < upper - 8 else { return nil }
            if y > lower {
                lower = y + 2
                next = label
            }
        }
        if let expected = others.compactMap({ index($0.title) }).min(), next != expected { return nil }
        var foundKey = false
        for marker in text.matches(of: solution) {
            guard let y = top(marker.range) else { return nil }
            if y < upper && y > lower {
                lower = y + 2
                foundKey = true
            }
        }
        guard (!printedKey || foundKey), upper - lower > 12 else { return nil }
        let band = CGRect(x: area.minX, y: lower, width: area.width, height: upper - lower)
        guard let visible = inkBounds(on: page, in: band) else { return nil }
        return SelectionRegion.capture(page: page, crop: visible)
    }

    // Trim paper margins by measuring rendered ink. PDF text bounds alone
    // exclude paths, figures and equations converted to outlines.
    private static func inkBounds(on page: PDFPage, in band: CGRect) -> CGRect? {
        guard band.width > 1, band.height > 1, band.width.isFinite, band.height.isFinite,
              let pdf = page.pageRef else { return nil }
        let scale = min(1.5, 1152 / max(band.width, band.height))
        let width = Int(ceil(band.width * scale)), height = Int(ceil(band.height * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -band.minX, y: -band.minY)
        context.drawPDFPage(pdf)
        defer { withExtendedLifetime(context) {} }
        var left = width, right = 0, first = height, last = 0
        for y in 0..<height {
            let row = pixels.advanced(by: y * width)
            for x in 0..<width where row[x] < 242 {
                left = min(left, x)
                right = max(right, x)
                first = min(first, y)
                last = max(last, y)
            }
        }
        guard left < right, first < last else { return nil }
        let bounds = CGRect(x: band.minX + CGFloat(left) / scale, y: band.minY + CGFloat(height - last - 1) / scale,
                            width: CGFloat(right - left + 1) / scale, height: CGFloat(last - first + 1) / scale)
        return bounds.insetBy(dx: -10, dy: -7).intersection(band)
    }
}

extension Turn {
    func isHint(for ref: Reference) -> Bool {
        mode == .hint && passage?.record == ref.record && passage?.revision == ref.revision && passage?.block == ref.block
    }
}

struct PracticeQuestion: Sendable {
    let selection: Reference
    let images: [Reference]
    let excerpt: String

    var reading: ChatReading {
        ChatReading(passage: selection, companions: images, excerpt: excerpt)
    }

    static let hint = "Give me one hint. Leave the conclusion for me to work out."
    static let check = "Check my argument and explain the first gap, if any. Let me repair it before giving a solution."

    var mode: TutorMode { selection.block == nil ? .hint : .proof }
    var prompt: String { selection.block == nil ? Self.hint : Self.check }
}

extension Library {
    func practiceQuestion(_ item: Saved, attempt id: UUID? = nil) throws -> PracticeQuestion {
        guard !item.record.archived, let exercise = item.record.content.exercise else {
            throw Problem.message("Open an available exercise.")
        }
        let attempt = exercise.attempts.first { $0.id == id }
        guard id == nil || attempt != nil else {
            throw Problem.message("Reopen the attempt you want to check.")
        }
        let ref = item.reference(block: id, quote: attempt?.summary ?? exercise.prompt)
        var images = [Reference]()
        if let source = attempt?.source ?? exercise.source, source.page != nil,
           source.region != nil || source.unit != nil || !source.quote.isEmpty {
            let paper = try dereference(source)
            guard !paper.record.archived, paper.contains(source) else {
                throw Problem.message("Check the exercise’s original reading before asking.")
            }
            for image in try exerciseReadings(for: source) {
                var link = image.reference
                if link.region?.snapshot == nil { link.region?.snapshot = try vault.put(image.png) }
                images.append(link)
            }
        }
        var excerpt = attempt?.question?.nonempty ?? exercise.prompt
        if let attempt { excerpt += "\n\n**My attempt**\n\n" + attempt.work }
        return PracticeQuestion(selection: ref, images: images, excerpt: excerpt)
    }

    func exerciseReadings(for ref: Reference) throws -> [ExerciseReading] {
        guard let first = ref.page, ref.region != nil || ref.unit != nil || !ref.quote.isEmpty else { return [] }
        let saved = try dereference(ref)
        guard saved.contains(ref), let source = saved.record.content.source, source.isPDF,
              let digest = source.original else { return [] }
        if let snapshot = ref.region?.snapshot {
            return [ExerciseReading(reference: ref, png: try vault.data(snapshot))]
        }
        guard let document = PDFDocument(data: try vault.data(digest)), first <= document.pageCount else { return [] }
        if let quote = ref.quote.nonempty {
            guard let page = document.page(at: first - 1), let text = page.string else { return [] }
            let matches = text.ranges(of: quote)
            guard matches.count == 1, let range = matches.first,
                  let selection = page.selection(for: NSRange(range, in: text)),
                  let area = SelectionRegion.capture(page: page, crop: selection.bounds(for: page).insetBy(dx: -3, dy: -2))
            else { return [] }
            var link = ref
            link.region = area
            return [ExerciseReading(reference: link, png: try area.png(from: page))]
        }
        guard ref.region == nil, let unit = source.units.first(where: { $0.id == ref.unit }),
              unit.first == first, unit.last >= first, unit.last - first < ReadingRange.maximum,
              unit.last <= source.pages, unit.last <= document.pageCount else { return [] }
        let hasKey = source.abstract.lowercased().contains(#/\b(?:printed |worked |includes? |with )(?:solutions|answers)\b/#)
        var result: [ExerciseReading] = []
        for number in first...unit.last {
            guard let page = document.page(at: number - 1) else { return [] }
            if number > first, ExerciseReading.writingSpace(page) { continue }
            guard let region = ExerciseReading.region(page, number: number, unit: unit, units: source.units, printedKey: hasKey)
            else { return [] }
            let selection = saved.reference(page: number, unit: unit.id, region: region)
            result.append(ExerciseReading(reference: selection, png: try region.png(from: page)))
        }
        return result
    }
}

/// Show only an identified question or a region the reader selected.
struct ExerciseOriginal: View {
    let reference: Reference
    let load: (Reference) async throws -> [ExerciseReading]
    let open: (Reference) -> Void
    @State private var images: [ExerciseReading] = []
    @State private var expanded = false
    @State private var enlarged = Set<Reference>()
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let first = images.first {
                preview(first)
                if images.count > 1 {
                    DisclosureGroup("Continue on \(images.count - 1) more \(images.count == 2 ? "page" : "pages")",
                                    isExpanded: $expanded) {
                        ForEach(images.dropFirst(), id: \.reference) { preview($0) }
                    }
                    .font(.subheadline)
                }
            }
        }
        .task(id: reference) {
            images = []
            expanded = false
            enlarged.removeAll()
            let result = try? await load(reference)
            guard !Task.isCancelled else { return }
            images = result ?? []
        }
    }

    @ViewBuilder private func preview(_ item: ExerciseReading) -> some View {
        if let source = CGImageSourceCreateWithData(item.png as CFData, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            let ref = item.reference
            let big = enlarged.contains(ref)
            VStack(spacing: 4) {
                let crop = Image(decorative: image, scale: 2).resizable().scaledToFit()
                let figure = Group {
                    if scheme == .dark { crop.colorInvert().hueRotation(.degrees(180)) } else { crop }
                }
                if big {
                    ScrollView(.horizontal) {
                        figure.frame(width: min(1_500, max(530, CGFloat(image.width) * 0.85)))
                    }.scrollBounceBehavior(.basedOnSize)
                } else {
                    Button { open(ref) } label: {
                        figure.frame(maxWidth: CGFloat(image.width) / 1.95)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open original question · \(ref.locator)")
                }
                HStack(spacing: 12) {
                    Button { open(ref) } label: {
                        Label("Original · \(ref.locator)", systemImage: "doc.text.magnifyingglass")
                    }
                    Spacer(minLength: 0)
                    Button {
                        if big { enlarged.remove(ref) } else { enlarged.insert(ref) }
                    } label: {
                        Label(big ? "Fit" : "Zoom", systemImage: big ? "minus.magnifyingglass" : "plus.magnifyingglass")
                    }
                }
                .font(.caption.weight(.medium)).buttonStyle(.plain).foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
                .padding(.horizontal, 3)
                .frame(minHeight: 28)
            }
            .padding(8)
            .background(scheme == .dark ? Color.black : Color.white, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.secondary.opacity(0.17)))
        }
    }
}
