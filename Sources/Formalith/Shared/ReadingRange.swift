import PDFKit

/// A run of whole pages in one revision. Crops and independent companions stay separate.
struct ReadingRange: Equatable {
    static let maximum = 4
    let first: Reference
    let pages: ClosedRange<Int>
    let stopBefore: String?

    init?(_ ref: Reference, through last: Int, stopBefore: String? = nil) {
        guard let page = ref.page, page > 0, last >= page, last - page < Self.maximum else { return nil }
        first = ref
        pages = page...last
        self.stopBefore = stopBefore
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
        let stop = stopBefore.map { "stop before the heading “\($0)” on PDF page \(pages.upperBound)" }
            ?? "stop after PDF page \(pages.upperBound)"
        return "Teach me \(label) in order. Explain the idea, notation and assumptions, then work through the examples. Link each page and \(stop)."
    }

    static func choices(from ref: Reference, in item: Saved, within limit: ReadingLimit = .book) -> [Self] {
        guard let page = ref.page, ref.region == nil, ref.quote.isEmpty, item.contains(ref),
              !item.record.archived, let source = item.record.content.source, source.isPDF,
              source.original != nil, page <= source.pages else { return [] }
        let end = limit.end(at: source.pages)
        guard page <= end else { return [] }
        let count = min(maximum, end - page + 1)
        return (0..<count).compactMap { offset in
            let last = page + offset
            guard item.contains(item.reference(page: last, unit: ref.unit)) else { return nil }
            return Self(ref, through: last, stopBefore: limit.heading(on: last))
        }
    }

    func next(in item: Saved, within limit: ReadingLimit = .book) -> Self? {
        guard item.id == first.record, item.revision == first.revision, !item.record.archived,
              let source = item.record.content.source, source.isPDF, source.original != nil,
              item.contains(first) else { return nil }
        var end = limit.end(at: source.pages)
        if let id = first.unit {
            guard let unit = source.units.first(where: { $0.id == id }) else { return nil }
            end = min(unit.last, end)
        }
        let last = pages.upperBound
        guard last < end else { return nil }
        let nextEnd = last + min(pages.count, end - last)
        return Self(item.reference(page: last + 1, unit: first.unit), through: nextEnd, stopBefore: limit.heading(on: nextEnd))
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

/// Keep the displayed attachments, persisted question and direct request in the same order.
struct ChatReading: Equatable, Sendable {
    var passage: Reference?
    var companions: [Reference] = []
    var excerpt: String?

    var references: [Reference] { [passage].compactMap { $0 } + companions }
    var range: ReadingRange? { ReadingRange(images: references) }

    // An editable excerpt replaces the first image. Never send a hidden screenshot with it.
    var images: [Reference] { excerpt?.nonempty == nil ? references : companions }

    var supportsPlan: Bool {
        (passage != nil || companions.isEmpty) && images.count <= ReadingRange.maximum &&
            images.allSatisfy { $0.page != nil && $0.region?.snapshot != nil }
    }

    func draft(_ text: String, mode: TutorMode, chat: UUID, sketch: Reference?, previous: Turn?) -> Turn {
        Turn(mode: mode, question: text, passage: passage, companions: companions.isEmpty ? nil : companions,
             status: .finished, chatID: chat, sketch: sketch, submittedExcerpt: excerpt).resumingDraft(previous)
    }
}

extension Turn {
    func nextPages(in state: LibraryState) -> ReadingRange? {
        guard mode == .teach, status == .finished, !isSavedQuestion, submittedExcerpt?.nonempty == nil,
              let current = ReadingRange(images: readings), let item = state.current[current.first.record],
              state.waiting[item.id] == nil, state.conflicts[item.id] == nil else { return nil }
        let chat = chatID.flatMap { state.current[$0]?.record }
        return current.next(in: item, within: chat?.readingLimit(for: current.first, in: state) ?? .book)
    }

    var chatReading: ChatReading {
        ChatReading(passage: passage, companions: companions ?? [], excerpt: submittedExcerpt)
    }
}
