import Foundation
#if os(macOS)
import Providers
#endif

enum Problem: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let detail): return detail }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nonempty: String? { trimmed.isEmpty ? nil : trimmed }
    var utf8Data: Data { Data(utf8) }
    var shortDigest: String { String(prefix(10)) }
    func clipped(_ count: Int) -> String {
        let start = prefix(count)
        return start.endIndex < endIndex ? String(start) + "…" : String(start)
    }
}

enum Codec {
    static func encode<T: Encodable>(_ value: T, pretty: Bool = false) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = pretty ? [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(type, from: data)
    }
}

struct InlineLink: Codable, Hashable, Sendable {
    var text: String
    var label: String
    var targets: [Reference]

    enum Status: String, Codable {
        case current = "Open", earlier = "Earlier version", ambiguous = "Choose edition or passage", missing = "Unavailable"
    }

    func status(in state: LibraryState) -> Status {
        guard let ref = targets.first else { return .missing }
        guard targets.count == 1 else { return .ambiguous }
        guard state.available(ref) else { return .missing }
        if let item = state.current[ref.record], item.revision == ref.revision {
            return item.contains(ref) ? .current : .missing
        }
        return .earlier
    }

    var resolved: Reference? { targets.count == 1 ? targets.first : nil }

    func displayLabel(in state: LibraryState) -> String {
        guard text.hasPrefix("[["), let ref = resolved, ref.block != nil,
              let item = state.current[ref.record], ref.revision == item.revision else { return label }
        return item.caption(for: ref).clipped(92)
    }
}

struct ReadingCitation: Encodable, Equatable {
    let text: String
    let label: String
    let status: String
    let page: String?
    let coveredBy: [String]
    let qualifiedBy: [String]
    let target: InlineLink
    var marker: Int?

    enum CodingKeys: String, CodingKey { case text, label, status, page, coveredBy, qualifiedBy, marker }

    init(_ link: InlineLink, among links: [InlineLink] = [], in state: LibraryState) {
        // Old messages retain their saved bytes. Only a second, unambiguous
        // base key in the same answer can supply a page in the reader.
        if let invalid = link.unverifiedSection {
            let matches = links.filter { $0.text == "[[\(invalid.key)]]" }
            if matches.count == 1, let ref = matches[0].resolved, let item = state.current[ref.record],
               link.inspectedPage(ref, in: item) {
                text = link.text
                label = matches[0].displayLabel(in: state)
                status = "Page only"
                page = ref.printedPage ?? ref.page.map(String.init)
                target = InlineLink(text: text, label: label, targets: [ref])
                coveredBy = []
                qualifiedBy = []
                return
            }
        }
        target = link
        text = link.text
        label = link.displayLabel(in: state)
        let availability = link.status(in: state)
        status = availability == .current ? "" : availability.rawValue
        let ref = link.resolved
        page = ref?.printedPage ?? ref?.page.map(String.init)
        coveredBy = availability == .current ? link.coveringNames(in: links) : []
        qualifiedBy = link.pageQualifiers(in: links, state: state)
    }
}

struct CitationMarkers {
    private var destinations: [Reference: Int] = [:]

    mutating func assign(_ links: [ReadingCitation]) -> [ReadingCitation] {
        links.map { link in
            guard link.text.hasPrefix("[["), let ref = link.target.resolved else { return link }
            var value = link
            if destinations[ref] == nil { destinations[ref] = destinations.count + 1 }
            value.marker = destinations[ref]
            return value
        }
    }
}

extension InlineLink {
    /// An image key already pins the edition and page. An unverified suffix
    /// must never turn a numbered list item into a new proof dependency.
    var unverifiedSection: (key: String, page: Int, number: String)? {
        guard targets.isEmpty,
              let token = text.wholeMatch(of: #/\[\[([RT]\d{1,4}):p(\d{1,6}):s(\d+(?:\.\d+)*)\]\]/#),
              let page = Int(token.2) else { return nil }
        return (String(token.1), page, String(token.3))
    }

    func inspectedPage(_ ref: Reference, in item: Saved) -> Bool {
        guard let invalid = unverifiedSection, ref.page == invalid.page, item.contains(ref),
              let source = item.record.content.source,
              !source.units.contains(where: { $0.sectionNumber == invalid.number }) else { return false }
        return ref.region == nil || ReadingRange(images: [ref]) != nil
    }

    func pageQualifiers(in links: [InlineLink], state: LibraryState) -> [String] {
        guard targets.count > 1, !text.hasPrefix("[["), NamedStatement.key(text) == nil else { return [] }
        let papers = targets.filter { target in
            guard let item = state.current[target.record], item.kind == .source else { return false }
            return target == item.ref && item.title.caseInsensitiveCompare(text) == .orderedSame
        }
        guard !papers.isEmpty else { return [] }
        return links.compactMap { other in
            guard other.text.hasPrefix("[[") || NamedStatement.key(other.text) != nil,
                  let page = other.resolved, page.page != nil,
                  papers.contains(where: { $0.record == page.record && $0.revision == page.revision }),
                  other.status(in: state) == .current,
                  links.lazy.filter({ $0.text == other.text }).prefix(2).count == 1 else { return nil }
            return other.text
        }
    }

    func coveringNames(in links: [InlineLink]) -> [String] {
        guard text.hasPrefix("[["), let ref = resolved else { return [] }
        return links.compactMap { name in
            guard !name.text.hasPrefix("[["), var target = name.resolved else { return nil }
            if ref.page != nil, ref.quote.isEmpty { target.quote = "" }
            if ref.block != nil, let key = NamedStatement.key(name.text),
               NamedStatement.key(target.quote) == key, ref.quote.isEmpty || NamedStatement.key(ref.quote) == key {
                target.quote = ref.quote
            }
            return target == ref ? name.text : nil
        }
    }
}

extension Array where Element == InlineLink {
    func readingCitations(in state: LibraryState) -> [ReadingCitation] {
        map { ReadingCitation($0, among: self, in: state) }
    }

    func displayText(_ body: String) -> String {
        var text = body
        if body.contains("formalith:") {
            let definition = #/(?m)^[ \t]*\[([^\]\n]{1,64})\]:[ \t]+formalith:\/\/\S+[ \t]*$/#
            let aliases = Set(body.matches(of: definition).map { String($0.1) })
            text = text.replacing(definition, with: "").trimmed
            text = text.replacing(#/\[([^\]\n]{1,128})\](?:\(formalith:\/\/[^)\n]+\)|\[([^\]\n]{1,64})\])/#) { match in
                if let alias = match.2, !aliases.contains(String(alias)) { return String(match.0) }
                return String(match.1)
            }
        }
        for key in self where key.text.hasPrefix("[[") && key.resolved != nil {
            for title in key.coveringNames(in: self) {
                let suffix = " " + key.text
                if NamedStatement.key(title) != nil {
                    text = text.replacingOccurrences(of: "[\(title)](#)" + suffix, with: title)
                    text = text.replacingOccurrences(of: "[\(title)]" + suffix, with: title)
                }
                text = text.replacingOccurrences(of: title + suffix, with: title)
            }
        }
        return text
    }
}

struct Reference: Codable, Hashable, Sendable {
    var record: UUID
    var revision: String
    var block: UUID?
    var page: Int?
    var unit: UUID?
    var file: String?
    var line: Int?
    var quote = ""
    var region: SelectionRegion?
    var sourceDigest: String?
    var sourceTitle: String?
    var printedPage: String?

    func sharesReadingPage(with other: Reference) -> Bool {
        record == other.record && revision == other.revision && page != nil && page == other.page &&
            (unit == nil || other.unit == nil || unit == other.unit)
    }

    var locator: String {
        var labels = [file, line.map { "line \($0)" }, page.map { printedPage.map { "p. \($0)" } ?? "p. \($0)" }].compactMap { $0 }
        if printedPage != nil, let page { labels.append("PDF \(page)") }
        if block != nil { labels.append("Section") }
        return labels.joined(separator: " · ")
    }
}

struct SelectionRegion: Codable, Hashable, Sendable {
    struct Point: Codable, Hashable, Sendable {
        var x: Double
        var y: Double
    }
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var outline: [Point] = []
    var snapshot: String?
}

struct Subject: Codable, Hashable, Sendable {
    var code = ""
    var parent: UUID?
    var overview = ""
}

struct Goal: Codable, Hashable, Sendable {
    enum Kind: String, CaseIterable, Codable, Sendable {
        case study = "Study", research = "Research", writing = "Writing", course = "Course"
    }
    var kind = Kind.study
    var parent: UUID?
    var objective = ""
    var notation = ""
    var decisions = ""
    var questions = ""
    var progress = ""
    var programme = ""
    var year = ""
    var term = ""
    var path: [Milestone] = []
    var primarySource: UUID?
    var syllabus: Reference?
    var syllabusUse: String?
    var study: UUID?
    var guidance = ""

    var grouping: String { [programme, year, term].compactMap(\.nonempty).joined(separator: " · ") }
}

struct Milestone: Codable, Identifiable, Hashable, Sendable {
    enum Stage: String, CaseIterable, Codable, Sendable {
        case next = "Up next", reading = "In progress", discussed = "Discussed", revisit = "Unclear", done = "Completed"
    }
    var id = UUID()
    var title: String
    var shortTitle: String?
    var reason = ""
    var source: Reference?
    var companions: [Reference]?
    var assignments: [CourseReading]?
    var stage = Stage.next
    var author = "You"
}

extension Goal {
    var sharedReason: String? {
        guard path.count > 1, let first = path.first?.reason.nonempty, path.allSatisfy({ $0.reason.trimmed == first }) else { return nil }
        return first
    }

    var sharedReading: Reference? {
        guard path.count > 1, let first = path.first?.source, first.page != nil,
              path.allSatisfy({ $0.source?.record == first.record && $0.source?.revision == first.revision && $0.source?.page != nil })
        else { return nil }
        return Reference(record: first.record, revision: first.revision)
    }
}

enum CatalogRights: String, Codable, Hashable, Sendable {
    case unknown, openAccess
}

struct CatalogEvidence: Codable, Hashable, Sendable {
    enum Basis: String, Codable, Hashable, Sendable {
        case observed, inferred, reported
    }

    var fields: [String]
    var locator: String
    var basis: Basis
    var observedAt = Date()
}

struct CatalogBibliography: Codable, Hashable, Sendable {
    var type: String?
    var container: String?
    var volume: String?
    var issue: String?
    var pages: String?
    var editor: String?
    var isbn: String?
    var issn: String?
}

struct Source: Codable, Hashable, Sendable {
    enum Kind: String, CaseIterable, Codable, Sendable {
        case paper = "Paper", textbook = "Textbook", lecture = "Lecture", syllabus = "Syllabus"
        case reference = "Reference", notes = "Notes"
    }
    enum Origin: String, CaseIterable, Codable, Sendable {
        case supplied = "Imported", discovered = "Discovered"
    }
    var type = Kind.paper
    var origin = Origin.supplied
    var filename = ""
    var original: String?
    var authors = ""
    var year = ""
    var edition = ""
    var publisher = ""
    var doi = ""
    var url = ""
    var abstract = ""
    var licence = ""
    var provenance = ""
    var confidence = ""
    var pages = 0
    var units: [SourceUnit] = []
    var printedPages: [String: String]?

    func pageLabel(_ page: Int) -> String {
        printedPages?[String(page)].map { "p. \($0) · PDF \(page)" } ?? "p. \(page)"
    }

    func uniqueUnit(on page: Int, preferred: UUID? = nil) -> SourceUnit? {
        let choices = units.filter { $0.first <= page && $0.last >= page }
        return choices.count == 1 ? choices[0] : choices.first { $0.id == preferred }
    }

    func passageUnit(on page: Int, quote: String, text: @autoclosure () -> String?) -> UUID? {
        let choices = units.filter { $0.first <= page && page <= $0.last }
        guard choices.count > 1 else { return choices.first?.id }
        guard let quote = quote.nonempty, let text = text() else { return nil }
        let matches = choices.filter { $0.passage(text, on: page).contains(quote) }
        return matches.count == 1 ? matches.first?.id : nil
    }

    var substitutions: [Substitution] = []
    var citationKey = ""
    var ruleVersion = 1
    var openPDF: String?
    var rights: CatalogRights?
    var catalogEvidence: [CatalogEvidence]?
    var bibliography: CatalogBibliography?
    var citationAsset: String?
    var transcriptions: [String: Transcription]?
    var editionLinks: [EditionLink]?

    struct EditionLink: Codable, Hashable, Sendable, Identifiable {
        enum Route: Codable, Hashable, Sendable {
            case automatic(Int), choose, page(Int, String), original(String)
        }
        var original: Reference
        var destination: String
        var candidates: [Int]
        var comparison: String
        var route: Route
        var id: String { "\(original.sourceDigest ?? "")/\(original.page ?? 0)" }
        var currentPage: Int? {
            switch route {
            case .automatic(let page), .page(let page, _): return page
            default: return nil
            }
        }
        var matched: Bool { if case .automatic = route { return true }; return false }
    }

    func link(for ref: Reference) -> EditionLink? {
        guard ref.sourceDigest != original, ref.page != nil else { return nil }
        return editionLinks?.first {
            $0.destination == original && $0.original.record == ref.record &&
                $0.original.sourceDigest == ref.sourceDigest && $0.original.page == ref.page
        }
    }

    struct Transcription: Codable, Hashable, Sendable {
        var original: String
        var recognized: String?
        var text: String
        var label: String {
            guard let recognized else { return "Manual transcription" }
            return recognized == text ? "Vision OCR · check notation" : "Edited OCR"
        }
        var passage: String { "[\(label)]\n" + text }
    }

    func transcription(_ page: Int) -> Transcription? {
        guard let entry = transcriptions?[String(page)], entry.original == original else { return nil }
        return entry
    }

    mutating func transcribe(page: Int, recognized: String?, text: String?) throws {
        guard isPDF, let original, page > 0, page <= pages else { throw Problem.message("Choose an available PDF page.") }
        if let text {
            guard text.nonempty != nil, text.utf8.count <= 262_144 else {
                throw Problem.message("Enter a nonempty transcription of at most 256 KiB.")
            }
            if transcriptions == nil { transcriptions = [:] }
            transcriptions?[String(page)] = Transcription(original: original, recognized: recognized, text: text)
        } else {
            transcriptions?.removeValue(forKey: String(page))
            if transcriptions?.isEmpty == true { transcriptions = nil }
        }
    }

    var isPDF: Bool { filename.lowercased().hasSuffix(".pdf") }

    static let textFormats: Set<String> = ["md", "markdown", "txt", "tex", "ltx", "typ", "rst"]
    var isReadingText: Bool {
        let ext = (filename as NSString).pathExtension.lowercased()
        return Self.textFormats.contains(ext) || ext == "org" || ext == "csv"
    }

    // Text has one reference location, even in older records with no physical PDF pages.
    var readingPages: Int { original != nil && isReadingText ? 1 : pages }
    var access: String { original == nil ? "Metadata only" : "Local copy" }
    var citation: String {
        [authors, year, publisher, edition].compactMap(\.nonempty).joined(separator: " · ")
    }
}

struct SourceUnit: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var title: String
    var first: Int
    var last: Int
    var heading: String?
    var until: String?

    var sectionNumber: String? {
        let heading = title.components(separatedBy: " › ").last ?? ""
        return heading.firstMatch(of: #/^\s*§?\s*(\d+(?:\.\d+)*)\b/#).map { String($0.1) }
    }

    func passage(_ text: String, on page: Int) -> String {
        var excerpt = text[...]
        if page == first, let heading, let start = excerpt.range(of: heading, options: .backwards) {
            excerpt = excerpt[start.lowerBound...]
        }
        if page == last, let until, let end = excerpt.range(of: until) {
            excerpt = excerpt[..<end.lowerBound]
        }
        return String(excerpt).trimmed
    }

    var label: String { first == last ? "p. \(first)" : "pp. \(first)–\(last)" }
}

struct Substitution: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var original: Reference
    var alternative: Reference
    var reason: String
}

struct Note: Codable, Hashable, Sendable {
    enum Kind: String, CaseIterable, Codable, Sendable {
        case study = "Study", concept = "Concept", argument = "Argument", idea = "Idea", journal = "Research log"
    }
    var type = Kind.study
    var originGoal: UUID?
    var blocks: [Block] = [Block()]
    var sources: [Reference] = []
    var draft = false
    var sessionRecord: Bool?
    var sketch: Sketch?

    // Both shared (true) and per-chat (false) records collect question/answer pairs.
    var collectsExchanges: Bool { sessionRecord != nil }

    var reviewSources: [Reference] {
        var seen = Set(blocks.flatMap { ($0.inlineLinks ?? []).compactMap(\.resolved) })
        return (sources + blocks.flatMap(\.citations)).filter { seen.insert($0).inserted }
    }
}

struct Block: Codable, Identifiable, Hashable, Sendable {
    enum Role: String, CaseIterable, Codable, Sendable {
        case paragraph = "Paragraph", heading = "Heading", equation = "Equation", definition = "Definition"
        case theorem = "Theorem", proof = "Proof", example = "Example", question = "Question"
        case observation = "Observation", code = "Code", assumption = "Assumption", notation = "Notation"
    }
    var id = UUID()
    var role = Role.paragraph
    var text = ""
    var citations: [Reference] = []
    var inlineLinks: [InlineLink]?
    var premises: [Premise] = []
    var author = "You"

    var markdown: String {
        switch role {
        case .paragraph: return text
        case .heading: return "## \(text)"
        case .equation: return "$$\n\(text)\n$$"
        case .code: return "\u{60}\u{60}\u{60}\n\(text)\n\u{60}\u{60}\u{60}"
        default: return "**\(role.rawValue).** \(text)"
        }
    }
}

struct Premise: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var reference: Reference
    var reason: String
    var requirement: String?
    var basis: Basis?
    var assessments: [Assessment] = []
    var accepted: Assessment? { assessments.last { $0.unresolved != true } }
    var current: Reference { accepted?.reference ?? reference }
    struct Assessment: Codable, Hashable, Sendable {
        var date = Date()
        var reference: Reference
        var evidence: String
        var basis: Basis?
        var unresolved: Bool?
    }
    struct Basis: Codable, Hashable, Sendable {
        var step: String
        var source: String
        var assumptions: String
        var goals: [Reference]
    }
}

struct Annotation: Codable, Hashable, Sendable {
    var passage: Reference
    var idea = ""
    var question = ""
    var answer = ""
    var conversation: UUID?
    var turn: UUID?
    var colour = "Amber"
    var reply: Reference?
    var settled: Bool?
    var displayed: String { answer.nonempty ?? idea.nonempty ?? question }
}

enum TutorMode: String, Codable, CaseIterable, Sendable {
    case discuss = "Discuss", teach = "Teach", hint = "Hint", example = "Example"
    case proof = "Check a step", research = "Investigate", edit = "Edit", formalize = "Formalize"
}

struct Dialogue: Codable, Hashable, Sendable {
    static func initialTitle(_ question: String) -> String { question.clipped(65) }

    func hasInitialTitle(_ title: String) -> Bool {
        guard let first = turns.first?.question else { return false }
        if title == Self.initialTitle(first) || title == first { return true }
        // Earlier mobile copies clipped paired replies at 72 characters and drafts at 80.
        return title.hasSuffix("…") && (title == first.clipped(72) || title == first.clipped(80))
    }

    var workspace: Bool?
    var origin: Reference?
    var turns: [Turn] = []
    var mode = TutorMode.discuss
    var study: UUID?
    var separateStudy: Bool?
}

struct UsageEntry: Codable, Identifiable, Hashable, Sendable {
    enum Purpose: String, Codable, Sendable { case answer, retry, prediction, insertion, merge, calculation }
    enum Route: String, Codable, Sendable { case subscription, api }

    var id: UUID
    var date = Date()
    var purpose: Purpose
    var route: Route
    var chat: UUID?
    var goal: UUID?
    var material: UUID?
    var retryOf: UUID?
    var profile: String?
    var chore: String?
    var assisting: UUID?
    var model: String?
    var effort: String?
    var samples: [TokenUsage] = []
    var status = "started"
    var seconds: Double = 0
    var waiting: Double = 0
    var tools = 0

    var active: Double { max(0, seconds - waiting) }
}

struct ReplySuggestions: Codable, Hashable, Sendable {
    let directions: [String]
    let draft: String
    let title: String?

    var valid: Bool {
        directions.count == 3 && Set(directions.map { $0.trimmed.lowercased() }).count == 3 &&
            directions.allSatisfy { (6...200).contains($0.trimmed.count) && !$0.contains("\n") } &&
            (2...800).contains(draft.trimmed.count) && (title?.count ?? 0) <= 40 &&
            (directions + [draft, title ?? ""]).allSatisfy { !$0.contains("[[") && !$0.contains("://") && !$0.contains("\0") }
    }
}

struct Turn: Codable, Identifiable, Hashable, Sendable {
    enum Status: String, Codable, Sendable { case started, finished, cancelled, failed, stale }
    var id = UUID()
    var date = Date()
    var mode: TutorMode
    var question: String
    var answer = ""
    var passage: Reference?
    var annotation: Reference?
    var companions: [Reference]?
    var readings: [Reference] { [passage].compactMap { $0 } + (companions ?? []) }
    var status = Status.started
    var trace = ""
    var provider = ""
    var chatID: UUID?
    var reportedTokens: Int64?
    var usage: UsageEntry?
    var request: String?
    var inlineLinks: [InlineLink]?
    var context: [Reference] = []
    var tools: [String] = []
    var changes: [Change]?
    var suggestions: ReplySuggestions?
    var suggestionUsage: UsageEntry?
    var consultedRecords: [UUID]?
    var sketch: Reference?
    var submittedExcerpt: String?

    var isSavedQuestion: Bool {
        status == .finished && provider.isEmpty && answer.isEmpty && question.nonempty != nil && usage == nil
    }

    func resumingDraft(_ previous: Turn?) -> Turn {
        guard let previous else { return self }
        var candidate = self
        candidate.id = previous.id
        return previous.matchesDraft(candidate) ? previous : self
    }

    func matchesDraft(_ other: Turn) -> Bool {
        isSavedQuestion && other.isSavedQuestion && id == other.id && chatID == other.chatID &&
            question == other.question && mode == other.mode && passage == other.passage && sketch == other.sketch &&
            (companions ?? []) == (other.companions ?? []) && submittedExcerpt == other.submittedExcerpt
    }

    struct Change: Codable, Hashable, Sendable {
        var original: Reference?
        var saved: Reference
        var title: String
        var reason: String
        var kind: Kind

        init(_ item: Saved, from original: Reference? = nil, reason: String) {
            self.original = item.kind == .proposal ? nil : original
            saved = item.ref
            title = item.title
            kind = item.kind
            self.reason = reason
        }

        func destination(in state: LibraryState) -> (action: String, ref: Reference) {
            guard kind == .proposal else { return (original == nil ? "Saved" : "Changes", saved) }
            guard let item = state.current[saved.record], let review = item.record.content.proposal,
                  item.revision == saved.revision || item.parents.contains(saved.revision) else {
                return ("Proposal", saved)
            }
            switch review.state {
            case .waiting: return ("Review", item.ref)
            case .declined: return ("Declined", item.ref)
            case .accepted:
                if let ref = review.acceptedRevision(in: state) { return ("Accepted", ref) }
                return ("Decision", item.ref)
            }
        }
    }
}

extension Array where Element == Turn.Change {
    func readingGroups(in state: LibraryState) -> (visible: [Turn.Change], more: [Turn.Change]) {
        guard count > 2 else { return (self, []) }
        var visible = [Turn.Change]()
        var more = [Turn.Change]()
        for change in self {
            let ref = change.destination(in: state).ref
            if change.kind == .proposal || state.current[ref.record]?.revision != ref.revision {
                visible.append(change)
            } else {
                more.append(change)
            }
        }
        return more.count > 1 ? (visible, more) : (self, [])
    }
}

struct Relation: Codable, Hashable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case related = "Related", illustrates = "Illustrates", buildsOn = "Builds on", contrasts = "Contrasts with", cites = "Cites"
    }
    var from: Reference
    var to: Reference
    var kind = Kind.related
    var tentative = false
    var reason: String
}

struct Exercise: Codable, Hashable, Sendable {
    var prompt = ""
    var hints: [String] = []
    var solution = ""
    var attempts: [Attempt] = []
    var source: Reference?
    var open = true
    var draft: Draft?
    var nextHint: String? { hints.first { !$0.trimmed.isEmpty && !working.hints.contains($0) } }

    var working: Draft {
        get { draft ?? Draft() }
        set { draft = newValue }
    }

    struct Passage {
        let text: String
        var heading: String?
        var markdown: String { (heading.map { "#### \($0)\n\n" } ?? "") + text }
    }

    func reading(showSolution: Bool, includeWork: Bool = false) -> [Passage] {
        var parts = [Passage(text: prompt)]
        if includeWork, let work = draft?.work.nonempty {
            parts.append(Passage(text: work, heading: "Draft"))
        }
        for (index, hint) in working.hints.enumerated() {
            parts.append(Passage(text: hint, heading: "Hint \(index + 1)"))
        }
        if showSolution && working.openedSolution, let solution = solution.nonempty {
            parts.append(Passage(text: solution, heading: "Solution"))
        }
        return parts
    }

    enum Support: String, CaseIterable, Codable, Sendable {
        case unspecified, independent, guided, solution
        var label: String {
            switch self {
            case .unspecified: "Unspecified"
            case .independent: "Unaided · self-report"
            case .guided: "With help"
            case .solution: "Read a solution"
            }
        }
    }

    struct Draft: Codable, Hashable, Sendable {
        var work = ""
        var support = Support.unspecified
        var hints: [String] = []
        var openedSolution = false
        var previous: UUID?
        var continuedWithHelp: Bool?

        var minimum: Support {
            if openedSolution { return .solution }
            if !hints.isEmpty || continuedWithHelp == true { return .guided }
            return .unspecified
        }

        var available: [Support] {
            switch minimum {
            case .solution: [.solution]
            case .guided: [.guided, .solution]
            default: Support.allCases
            }
        }

        mutating func showHint(_ text: String) {
            hints.append(text)
            if !available.contains(support) { support = minimum }
        }

        mutating func showSolution() {
            openedSolution = true
            support = .solution
        }
    }

    struct Attempt: Codable, Identifiable, Hashable, Sendable {
        var id = UUID()
        var date = Date()
        var work: String
        var feedback = ""
        var question: String?
        var source: Reference?
        var support: Support?
        var hints: [String]?
        var previous: UUID?

        var summary: String {
            let how = (support ?? .unspecified).label
            return "\(question ?? "")\nAttempt \(id) · \(how)\n\(work)"
        }
    }

    @discardableResult
    mutating func submit(id: UUID = UUID(), date: Date = Date()) throws -> Attempt {
        let entry = working
        guard prompt.nonempty != nil, entry.work.nonempty != nil else {
            throw Problem.message("Supply the question and your argument before saving an attempt.")
        }
        guard entry.available.contains(entry.support) else {
            throw Problem.message("Keep the hints or solution you opened with this attempt.")
        }
        let attempt = Attempt(id: id, date: date, work: entry.work, question: prompt, source: source,
                              support: entry.support, hints: entry.hints, previous: entry.previous)
        attempts.append(attempt)
        draft = nil
        return attempt
    }

    mutating func resume(_ previous: Attempt) throws {
        guard working.work.trimmed.isEmpty else { throw Problem.message("Save your current attempt before continuing another.") }
        var next = working
        next.work = previous.work
        next.previous = previous.id
        for hint in previous.hints ?? [] where !next.hints.contains(hint) { next.showHint(hint) }
        if previous.support == .solution { next.showSolution() }
        if previous.support == .guided {
            next.continuedWithHelp = true
            if !next.available.contains(next.support) { next.support = next.minimum }
        }
        draft = next
    }
}

enum FileValue: Codable, Hashable, Sendable {
    case text(String)
    case asset(String)

    var text: String? {
        if case .text(let value) = self { return value }
        return nil
    }
}

struct Project: Codable, Hashable, Sendable {
    enum Kind: String, CaseIterable, Codable, Sendable {
        case manuscript = "LaTeX", script = "Python", sage = "SageMath", notebook = "Notebook", lean = "Lean"
    }
    var language: Kind
    var root: String
    var files: [String: FileValue]
    var citations: [Citation] = []
    var paperReadings: [Reference]?
    var basis: Reference?
    var suppliedRun: [String: String]?
    var declaration = ""
    var proofTarget: String?
    var remarks: [Remark] = []
    var remote: Baseline?

    struct Baseline: Codable, Hashable, Sendable {
        var destination: String
        var branch: String
        var commit: String
        var files: [String: String]
    }

    struct Citation: Codable, Identifiable, Hashable, Sendable {
        var id = UUID()
        var source: Reference
        var key: String
        var metadata: Reference?
        var pinned: Bool?
        var current: Reference { metadata ?? source }
    }

    struct Remark: Codable, Identifiable, Hashable, Sendable {
        var id = UUID()
        var file: String
        var line: Int
        var text: String
        var quote = ""
        var resolved = false
    }
}

struct ResultRecord: Codable, Hashable, Sendable {
    enum State: String, Codable, Sendable { case completed, failed, cancelled, incomplete }
    var input: Reference?
    var source: String
    var action: String
    var started = Date()
    var finished = Date()
    var state: State
    var output = ""
    var diagnostics = ""
    var environment = ""
    var files: [String: String] = [:]
    var execution: String?
    var comparison: Comparison?
    var runRequest: String?

    var readerOutput: String {
        guard action == "Lean check" else { return output }
        return output.components(separatedBy: "\n").map { line in
            guard line.hasPrefix("Informal source: ") else { return line }
            let fields = line.dropFirst("Informal source: ".count).split(separator: " ", maxSplits: 3)
            guard fields.count == 4, UUID(uuidString: String(fields[0])) != nil, fields[1] == "@",
                  fields[2].count == 64, fields[2].allSatisfy(\.isHexDigit) else { return line }
            return "Informal source" + (fields[3].hasPrefix(".") ? "" : " · ") + fields[3]
        }.joined(separator: "\n")
    }

    struct Comparison: Codable, Hashable, Sendable {
        var condition: String
        var observed: String
        var matched: Bool
    }
}

struct Proposal: Codable, Hashable, Sendable {
    enum State: String, Codable, Sendable { case waiting, accepted, declined }
    var target: Reference?
    var title: String
    var change: String
    var explanation: String
    var state = State.waiting
    var turn: UUID?
    var heads: [String] = []
    var role = "edit"
    var candidate: String?
    var attachments: [String]?
    var applied: Reference?

    var reviewExplanation: String? {
        role == "draft" && explanation == "Study draft from \(title)" ? nil : explanation.nonempty
    }

    func proposedRecord() throws -> Record {
        guard let candidate else { throw Problem.message("The proposed content is unavailable.") }
        let record = try Codec.decode(Record.self, candidate.utf8Data)
        try record.validate()
        let joinedChat = role == "merge" && turn == nil && heads.count > 1 &&
            target.map { $0.record == record.id && heads.contains($0.revision) } == true
        guard record.kind != .proposal, record.kind != .result, record.kind != .conversation || joinedChat,
              target == nil || target?.record == record.id else { throw Problem.message("Mismatched change target.") }
        return record
    }

    func acceptedRevision(in library: LibraryState) -> Reference? {
        guard state == .accepted, let record = try? proposedRecord() else { return nil }
        if let applied { return applied.record == record.id ? applied : nil }
        guard let unchanged = library.current[record.id], unchanged.record == record else { return nil }
        return unchanged.ref
    }

    var proposedPremise: Premise? {
        guard role == "premise", let target, let block = target.block, let candidate,
              let record = try? Codec.decode(Record.self, candidate.utf8Data), record.id == target.record else { return nil }
        return record.content.note?.blocks.first { $0.id == block }?.premises.last
    }
}

enum Content: Codable, Hashable, Sendable {
    case subject(Subject)
    case goal(Goal)
    case source(Source)
    case note(Note)
    case annotation(Annotation)
    case conversation(Dialogue)
    case relation(Relation)
    case exercise(Exercise)
    case project(Project)
    case result(ResultRecord)
    case proposal(Proposal)
}

enum Kind: String, Codable, CaseIterable, Sendable {
    case subject, goal, source, note, annotation, conversation, relation, exercise
    case manuscript, python, sage, notebook, lean, result, proposal
}

struct Record: Codable, Hashable, Identifiable, Sendable {
    var schema = 1
    var id = UUID()
    var title: String
    var shortTitle: String?
    var content: Content
    var goals: [UUID] = []
    var subjects: [UUID] = []
    var tags: [String] = []
    var importance: [String: Int] = [:]
    var archived = false

    var kind: Kind {
        switch content {
        case .subject: return .subject
        case .goal: return .goal
        case .source: return .source
        case .note: return .note
        case .annotation: return .annotation
        case .conversation: return .conversation
        case .relation: return .relation
        case .exercise: return .exercise
        case .result: return .result
        case .proposal: return .proposal
        case .project(let project):
            switch project.language {
            case .manuscript: return .manuscript
            case .lean: return .lean
            case .notebook: return .notebook
            case .script: return .python
            case .sage: return .sage
            }
        }
    }

    var text: String {
        switch content {
        case .subject(let value): return value.overview
        case .goal(let value): return value.objective
        case .source(let value): return [value.citation, value.abstract, value.doi].compactMap(\.nonempty).joined(separator: "\n")
        case .note(let value): return value.blocks.map(\.markdown).joined(separator: "\n\n")
        case .conversation(let value): return value.turns.flatMap { [$0.question, $0.answer] }.joined(separator: "\n\n")
        case .annotation(let value): return value.displayed
        case .relation(let value): return value.reason
        case .exercise(let value): return value.prompt
        case .project(let value): return value.files[value.root]?.text ?? ""
        case .result(let value): return value.output
        case .proposal(let value): return value.change
        }
    }

    func priority(in goalID: UUID?) -> Int {
        if let goalID, let score = importance[goalID.uuidString] { return score }
        if case .source(let source) = content, source.origin == .supplied { return 4 }
        return 3
    }

    func belongs(to goal: UUID?) -> Bool {
        guard let goal else { return true }
        return id == goal || goals.contains(goal)
    }

    var assets: [String] {
        var values: [String?] = []
        switch content {
        case .goal(let value):
            values.append(value.syllabus?.region?.snapshot)
            for step in value.path {
                values.append(step.source?.region?.snapshot)
                values += (step.companions ?? []).map { $0.region?.snapshot }
            }
        case .source(let value):
            values += [value.original, value.citationAsset]
            values += value.substitutions.flatMap { [$0.original.region?.snapshot, $0.alternative.region?.snapshot] }
        case .relation(let value): values += [value.from.region?.snapshot, value.to.region?.snapshot]
        case .exercise(let value):
            values.append(value.source?.region?.snapshot)
            values.append(contentsOf: value.attempts.compactMap { $0.source?.region?.snapshot })
        case .annotation(let value): values.append(value.passage.region?.snapshot)
        case .proposal(let value): values += value.attachments ?? []
        case .project(let value):
            values.append(value.basis?.region?.snapshot)
            values += (value.paperReadings ?? []).map { $0.region?.snapshot }
            if let supplied = value.suppliedRun { values += supplied.values.map(Optional.some) }
            for case .asset(let digest) in value.files.values { values.append(digest) }
            if let remote = value.remote { values += remote.files.values.map(Optional.some) }
        case .conversation(let value):
            values.append(value.origin?.region?.snapshot)
            for turn in value.turns {
                values += [turn.request, turn.passage?.region?.snapshot]
                values += (turn.companions ?? []).map { $0.region?.snapshot }
                values += (turn.inlineLinks ?? []).flatMap(\.targets).compactMap { $0.region?.snapshot }
            }
        case .result(let value): values += value.files.values.map(Optional.some) + [value.execution]
        case .note(let value):
            values += [value.sketch?.drawing, value.sketch?.preview]
            values += (value.sources + value.blocks.flatMap(\.citations)).compactMap { $0.region?.snapshot }
            values += value.blocks.flatMap { $0.inlineLinks ?? [] }.flatMap(\.targets).compactMap { $0.region?.snapshot }
            for premise in value.blocks.flatMap(\.premises) {
                values.append(premise.reference.region?.snapshot)
                values += premise.assessments.map { $0.reference.region?.snapshot }
            }
        default: break
        }
        return Array(Set(values.compactMap { $0 })).sorted()
    }
}

struct Saved: Identifiable, Hashable, Sendable {
    var record: Record
    var revision: String
    var date: Date
    var author: String
    var parents: [String] = []
    static let keptBothAuthor = "Formalith · both versions saved"
    var keptBothVersions: Bool { author == Self.keptBothAuthor && parents.count > 1 }

    func alternateAnswer(_ received: Turn, id: UUID) -> Record {
        let source = reference(block: received.id)
        var turn = received
        turn.chatID = id
        turn.usage?.chat = id
        turn.suggestionUsage?.chat = id
        if !turn.context.contains(source) { turn.context.append(source) }
        return Record(id: id, title: "Another answer · " + title,
                      content: .conversation(Dialogue(origin: source, turns: [turn], mode: turn.mode)),
                      goals: record.goals, subjects: record.subjects)
    }

    var id: UUID { record.id }
    var ref: Reference { reference() }
    var title: String { record.title }
    var kind: Kind { record.kind }
}

extension Content {
    var subject: Subject? {
        get { if case .subject(let value) = self { return value }; return nil }
        set { if let newValue { self = .subject(newValue) } }
    }
    var goal: Goal? {
        get { if case .goal(let value) = self { return value }; return nil }
        set { if let newValue { self = .goal(newValue) } }
    }
    var source: Source? {
        get { if case .source(let value) = self { return value }; return nil }
        set { if let newValue { self = .source(newValue) } }
    }
    var note: Note? {
        get { if case .note(let value) = self { return value }; return nil }
        set { if let newValue { self = .note(newValue) } }
    }
    var annotation: Annotation? {
        get { if case .annotation(let value) = self { return value }; return nil }
        set { if let newValue { self = .annotation(newValue) } }
    }
    var conversation: Dialogue? {
        get { if case .conversation(let value) = self { return value }; return nil }
        set { if let newValue { self = .conversation(newValue) } }
    }
    var relation: Relation? {
        get { if case .relation(let value) = self { return value }; return nil }
        set { if let newValue { self = .relation(newValue) } }
    }
    var exercise: Exercise? {
        get { if case .exercise(let value) = self { return value }; return nil }
        set { if let newValue { self = .exercise(newValue) } }
    }
    var project: Project? {
        get { if case .project(let value) = self { return value }; return nil }
        set { if let newValue { self = .project(newValue) } }
    }
    var proposal: Proposal? {
        get { if case .proposal(let value) = self { return value }; return nil }
        set { if let newValue { self = .proposal(newValue) } }
    }
}
