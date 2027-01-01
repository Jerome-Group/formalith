import PDFKit

/// A run of whole pages in one revision. Crops and independent companions stay separate.
struct ReadingRange: Equatable {
    static let maximum = 4
    let first: Reference
    let pages: ClosedRange<Int>

    init?(_ ref: Reference, through last: Int) {
        guard let page = ref.page, page > 0, last >= page, last - page < Self.maximum else { return nil }
        first = ref
        pages = page...last
    }

    init?(images: [Reference]) {
        guard let first = images.first, let last = images.last?.page else { return nil }
        self.init(first, through: last)
        guard pages.count == images.count else { return nil }
        for (number, ref) in zip(pages, images) {
            guard ref.record == first.record, ref.revision == first.revision,
                  ref.sourceDigest == first.sourceDigest, ref.unit == first.unit, ref.page == number,
                  let region = ref.region, region.snapshot != nil, region.outline.isEmpty,
                  region.x == 0, region.y == 0, region.width == 1, region.height == 1 else { return nil }
        }
    }

    var label: String {
        pages.count == 1 ? "PDF page \(pages.lowerBound)" : "PDF pages \(pages.lowerBound)–\(pages.upperBound)"
    }

    var question: String {
        "Teach me \(label) in order. Explain the idea, notation and assumptions, then work through the examples. Link each page and stop after PDF page \(pages.upperBound)."
    }

    func next(in item: Saved) -> Self? {
        guard item.id == first.record, item.revision == first.revision, !item.record.archived,
              let source = item.record.content.source, source.isPDF, source.original != nil,
              item.contains(first) else { return nil }
        let end: Int
        if let id = first.unit {
            guard let unit = source.units.first(where: { $0.id == id }) else { return nil }
            end = min(unit.last, source.pages)
        } else { end = source.pages }
        let last = pages.upperBound
        guard last < end else { return nil }
        return Self(item.reference(page: last + 1, unit: first.unit), through: last + min(pages.count, end - last))
    }
}

extension Library {
    func pageImages(_ ref: Reference, through last: Int? = nil) throws -> (first: Reference, rest: [Reference]) {
        let saved = try dereference(ref)
        guard saved.contains(ref), let first = ref.page, let source = saved.record.content.source,
              source.isPDF, let digest = source.original else {
            throw Problem.message("Choose a page of an available PDF.")
        }
        let end = last ?? first
        guard end >= first, end - first < ReadingRange.maximum, end <= source.pages,
              saved.contains(saved.reference(page: end, unit: ref.unit)),
              let document = PDFDocument(data: try vault.data(digest)), end <= document.pageCount else {
            throw Problem.message("Choose up to four consecutive pages in this reading.")
        }
        func capture(_ number: Int) throws -> Reference {
            try autoreleasepool {
                guard let page = document.page(at: number - 1) else {
                    throw Problem.message("The selected PDF page is unavailable.")
                }
                var region = SelectionRegion(x: 0, y: 0, width: 1, height: 1)
                region.snapshot = try vault.put(region.png(from: page))
                return saved.reference(page: number, unit: ref.unit, region: region)
            }
        }
        return try (capture(first), (first..<end).map { try capture($0 + 1) })
    }
}
