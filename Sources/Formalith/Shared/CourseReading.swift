import Foundation

/// The reading list belongs to the step. Only the selected passage belongs to a question.
struct CourseReading: Codable, Hashable, Sendable {
    let title: String
    let start: Reference
    let through: Int?
    var stopBefore: String?

    var pages: ClosedRange<Int>? {
        guard let first = start.page, let through, first > 0, through >= first, through <= 1_000_000 else { return nil }
        return first...through
    }

    var location: String {
        guard let pages else { return "Text" }
        return pages.count == 1 ? "PDF page \(pages.lowerBound)" : "PDF pages \(pages.lowerBound)–\(pages.upperBound)"
    }

    var isValid: Bool {
        if let stopBefore {
            guard pages != nil, stopBefore.nonempty != nil, stopBefore.count <= 160,
                  !stopBefore.contains(where: \.isNewline) else { return false }
        }
        return title.nonempty != nil && title.count <= 500 && start.quote.isEmpty && start.region == nil &&
            start.file == nil && start.line == nil && start.block == nil && start.revision.count == 64 &&
            start.sourceDigest?.count == 64 &&
            (pages != nil || (start.page == nil && through == nil && start.unit == nil))
    }

    func source(in state: LibraryState) -> Saved? {
        guard isValid, let item = state.current[start.record], !item.record.archived,
              state.conflicts[item.id] == nil, state.waiting[item.id] == nil, item.contains(start),
              let source = item.record.content.source, source.original == start.sourceDigest else { return nil }
        if let through {
            guard source.isPDF, item.contains(item.reference(page: through, unit: start.unit)) else { return nil }
        } else if !source.isReadingText { return nil }
        return item
    }

    func contains(_ ref: Reference) -> Bool {
        guard start.record == ref.record, start.revision == ref.revision else { return false }
        if let pages { return ref.page.map(pages.contains) == true }
        return ref.page == nil || ref.page == 1
    }

    static func validate(_ list: [Self]) throws {
        guard list.count <= 128, list.allSatisfy(\.isValid) else {
            throw Problem.message("Choose up to 128 titled readings with a text source or a valid range of PDF pages.")
        }
        var seen: [UUID: [ClosedRange<Int>]] = [:]
        for reading in list {
            let pages = reading.pages ?? 1...1
            guard seen[reading.start.record]?.contains(where: pages.overlaps) != true else {
                throw Problem.message("Keep the readings from each source separate within a step. These pages overlap.")
            }
            seen[reading.start.record, default: []].append(pages)
        }
    }
}

enum ReadingLimit {
    case book
    case section(CourseReading)
    case stop

    func end(at last: Int) -> Int {
        switch self {
        case .book: last
        case .section(let entry): min(entry.through ?? 0, last)
        case .stop: 0
        }
    }

    func heading(on page: Int) -> String? {
        guard case .section(let entry) = self, entry.through == page else { return nil }
        return entry.stopBefore
    }
}

extension Record {
    /// A missing assignment allows normal page navigation. A gap in an assigned book stops it.
    func readingLimit(for ref: Reference, in state: LibraryState) -> ReadingLimit {
        guard let origin = content.conversation?.origin, let stepID = origin.block,
              let item = state.current[origin.record], let course = item.record.content.goal,
              course.kind == .course, goals.contains(item.id) else { return .book }
        guard !item.record.archived, state.waiting[item.id] == nil, state.conflicts[item.id] == nil,
              let step = course.path.first(where: { $0.id == stepID }) else { return .stop }
        let readings = (step.assignments ?? []).filter { $0.start.record == ref.record }
        guard !readings.isEmpty else { return .book }
        guard let match = readings.first(where: { $0.contains(ref) }), match.source(in: state) != nil else { return .stop }
        return .section(match)
    }
}
