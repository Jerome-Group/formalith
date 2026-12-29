import Foundation
import Vault

extension Catalog {
    static func discover(_ query: String, via provider: Provider, limit: Int = 20) async throws -> [Record] {
        guard let query = query.nonempty, query.count <= 500, (1...50).contains(limit) else {
            throw Problem.message("Enter a search of 1 to 500 characters and request up to 50 results.")
        }
        switch provider {
        case .crossref:
            let url = endpoint(host: "api.crossref.org", path: "/works", query: [
                URLQueryItem(name: "query.bibliographic", value: query),
                URLQueryItem(name: "rows", value: String(limit)),
            ])
            let response = try await CatalogHTTP.fetch(url, accept: "application/json", limit: 12 * 1024 * 1024)
            return try crossrefRecords(response.data)
        case .arxiv:
            let phrase = query.replacingOccurrences(of: "\"", with: " ").replacingOccurrences(of: "\\", with: " ")
            let url = endpoint(host: "export.arxiv.org", path: "/api/query", query: [
                URLQueryItem(name: "search_query", value: "all:\"\(oneLine(phrase))\""),
                URLQueryItem(name: "max_results", value: String(limit)),
            ])
            let response = try await ArXivRequests.shared.fetch(url)
            return try arxivRecords(response.data)
        }
    }

    static func enrich(_ record: Record) async throws -> Record {
        guard case .source(let source) = record.content, let doi = normalizeDOI(source.doi) else {
            throw Problem.message("Enter a valid DOI before looking up its metadata.")
        }
        let url = doiEndpoint(doi)
        let response = try await CatalogHTTP.fetch(url, accept: "application/json", limit: 4 * 1024 * 1024)
        let result = try JSONDecoder().decode(CrossrefResponse<CrossrefWork>.self, from: response.data).message
        guard let hit = result.record else { throw Problem.message("Crossref returned no title for this DOI.") }
        return try mergeDOILookup(record, hit: hit)
    }

    static func downloadPDF(for record: Record, into vault: Vault) async throws -> Record {
        guard case .source(var source) = record.content, source.original == nil,
              source.rights == .openAccess, let link = source.openPDF, let url = URL(string: link),
              source.catalogEvidence?.contains(where: { $0.basis == .reported && $0.fields.contains("openPDF") }) == true else {
            throw Problem.message("Choose a metadata-only result with an advertised open-access PDF.")
        }
        let response = try await CatalogHTTP.fetch(url, accept: "application/pdf", limit: 96 * 1024 * 1024,
                                                   redirects: .publicPDF)
        let mediaType = response.mimeType?.lowercased()
        guard mediaType == "application/pdf" || mediaType == "application/octet-stream" else {
            throw Problem.message("The publisher returned a page in place of a PDF. Open the source link in your browser.")
        }
        let candidate = response.url.lastPathComponent
        source.filename = (candidate as NSString).pathExtension.lowercased() == "pdf" ? candidate : "article.pdf"
        var delivered = URLComponents(url: response.url, resolvingAgainstBaseURL: false)
        delivered?.query = nil
        delivered?.fragment = nil
        let endpoint = delivered?.url?.absoluteString ?? url.host ?? ""
        let provenance = "\(link) · Delivered by \(endpoint) · SHA-256 \(response.data.digest)"
        var inspected = Source()
        inspected.catalogEvidence = []
        _ = try readPDF(response.data, into: &inspected, fallback: record.title, locator: provenance)
        source.pages = inspected.pages
        source.units = inspected.units
        source.printedPages = inspected.printedPages
        source.catalogEvidence?.append(.init(fields: ["filename", "original", "pages", "units"],
                                             locator: provenance, basis: .observed))
        source.provenance += "\nPDF acquisition · \(provenance)"
        var updated = record
        updated.content = .source(source)
        try updated.validate()
        source.original = try vault.put(response.data)
        updated.content = .source(source)
        return updated
    }

    static func crossrefRecords(_ data: Data) throws -> [Record] {
        try JSONDecoder().decode(CrossrefResponse<CrossrefSearch>.self, from: data).message.items.compactMap(\.record)
    }

    static func arxivRecords(_ data: Data) throws -> [Record] {
        guard let xml = String(data: data, encoding: .utf8), !xml.contains("<!DOCTYPE") else {
            throw Problem.message("arXiv returned an unreadable search response.")
        }
        let parser = XMLParser(data: data)
        let feed = ArXivFeed()
        parser.delegate = feed
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), feed.isFeed else { throw Problem.message("arXiv returned an unreadable search response.") }
        if let error = feed.apiError { throw Problem.message(error) }
        return feed.records
    }

    static func mergeDOILookup(_ record: Record, hit: Record) throws -> Record {
        guard case .source(var source) = record.content, case .source(let remote) = hit.content,
              let doi = normalizeDOI(source.doi), doi == normalizeDOI(remote.doi) else {
            throw Problem.message("Crossref returned a different DOI. Check the identifier before trying again.")
        }
        let local = Set(words(record.title))
        let returned = Set(words(hit.title))
        let observedTitle = source.catalogEvidence?.contains { $0.fields.contains("title") } == true
        let fallbackTitles = [source.filename, source.citationKey].compactMap(\.nonempty)
            .map { Set(words(($0 as NSString).deletingPathExtension)) } + [Set(words("Untitled source"))]
        let needsTitle = !observedTitle && fallbackTitles.contains(local)
        let shared = local.intersection(returned).count
        let titleAgrees = !local.isEmpty && !returned.isEmpty && shared * 5 >= max(local.count, returned.count) * 4
        if !needsTitle, !titleAgrees {
            throw Problem.message("The DOI metadata has a different title. Check that it identifies this source.")
        }
        let inferredDOI = source.catalogEvidence?.contains { $0.fields.contains("doi") && $0.basis == .inferred } == true
        if needsTitle, inferredDOI, !titleAgrees,
           Set(words(source.authors)).intersection(words(remote.authors)).isEmpty {
            throw Problem.message("The DOI was inferred from the source. Enter the work's title before enriching it.")
        }
        var updated = record
        var changed = ["doi"]
        if needsTitle, hit.title != record.title {
            updated.title = hit.title
            changed.append("title")
        }
        let textFields: [(String, WritableKeyPath<Source, String>)] = [
            ("authors", \.authors), ("year", \.year), ("publisher", \.publisher), ("abstract", \.abstract),
            ("edition", \.edition), ("url", \.url), ("licence", \.licence),
        ]
        for (name, field) in textFields where source[keyPath: field].isEmpty && !remote[keyPath: field].isEmpty {
            source[keyPath: field] = remote[keyPath: field]
            changed.append(name)
        }
        if source.bibliography == nil, let details = remote.bibliography {
            source.bibliography = details
            changed.append("bibliography")
        }
        if source.openPDF == nil, let link = remote.openPDF, remote.rights == .openAccess {
            source.openPDF = link
            source.rights = .openAccess
            changed += ["openPDF", "rights"]
        }
        source.doi = doi
        if !source.provenance.contains(remote.provenance) {
            source.provenance = [source.provenance.nonempty, remote.provenance.nonempty].compactMap { $0 }.joined(separator: "\n")
        }
        let locator = doiEndpoint(doi).absoluteString
        var existing = source.catalogEvidence ?? []
        let alreadyVerifiedDOI = existing.contains { $0.locator == locator && $0.fields.contains("doi") }
        if alreadyVerifiedDOI { changed.removeAll { $0 == "doi" } }
        if !changed.isEmpty { existing.append(.init(fields: changed, locator: locator, basis: .reported)) }
        source.catalogEvidence = existing
        updated.content = .source(source)
        var tags = Set(record.tags)
        updated.tags += suggestedTags(for: updated).filter { tags.insert($0).inserted }
        return updated
    }

    fileprivate static func doiEndpoint(_ doi: String) -> URL {
        endpoint(host: "api.crossref.org", path: "/works/" + doi)
    }

    private static func endpoint(host: String, path: String, query: [URLQueryItem] = []) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = path
        if !query.isEmpty { components.queryItems = query }
        return components.url!
    }

    fileprivate static func markupText(_ text: String) -> String {
        var result = text.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        for (entity, character) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""),
                                    ("&apos;", "'"), ("&nbsp;", " ")] {
            result = result.replacingOccurrences(of: entity, with: character)
        }
        return oneLine(result)
    }
}

private struct CrossrefResponse<Message: Decodable>: Decodable {
    var message: Message
}

private struct CrossrefSearch: Decodable {
    var items: [CrossrefWork]
}

private struct CrossrefWork: Decodable {
    struct Person: Decodable {
        var given: String?
        var family: String?
        var name: String?
        var formatted: String? {
            name?.nonempty ?? [family?.nonempty, given?.nonempty].compactMap { $0 }.joined(separator: ", ").nonempty
        }
    }

    struct WorkDate: Decodable {
        var dateParts: [[Int?]]?
        enum CodingKeys: String, CodingKey { case dateParts = "date-parts" }
        var year: Int? {
            guard let row = dateParts?.first, let first = row.first else { return nil }
            return first
        }
    }

    struct License: Decodable {
        var url: String?
        var version: String?
        var delayInDays: Int?
        enum CodingKeys: String, CodingKey {
            case url = "URL"
            case version = "content-version"
            case delayInDays = "delay-in-days"
        }
        var isOpen: Bool {
            guard let url, let value = URLComponents(string: url),
                  ["http", "https"].contains(value.scheme?.lowercased() ?? ""),
                  value.host?.lowercased() == "creativecommons.org", value.user == nil, value.password == nil,
                  delayInDays == 0 else { return false }
            return value.path.wholeMatch(
                of: #/\/(?:licenses\/(?:by|by-sa|by-nd|by-nc|by-nc-sa|by-nc-nd)|publicdomain\/(?:zero|mark))\/[0-9]+\.[0-9]+(?:\/[A-Za-z-]+)?\/?/#
            ) != nil
        }
    }

    struct Link: Decodable {
        var url: String?
        var mime: String?
        var version: String?
        var application: String?
        enum CodingKeys: String, CodingKey {
            case url = "URL"
            case mime = "content-type"
            case version = "content-version"
            case application = "intended-application"
        }
    }

    var doi: String?
    var url: String?
    var title: [String]?
    var type: String?
    var author: [Person]?
    var editor: [Person]?
    var publisher: String?
    var issued: WorkDate?
    var published: WorkDate?
    var abstract: String?
    var container: [String]?
    var edition: String?
    var volume: String?
    var issue: String?
    var page: String?
    var isbn: [String]?
    var issn: [String]?
    var license: [License]?
    var link: [Link]?

    enum CodingKeys: String, CodingKey {
        case title, type, author, editor, publisher, issued, published, abstract, volume, issue, page, license, link
        case doi = "DOI"
        case url = "URL"
        case isbn = "ISBN"
        case issn = "ISSN"
        case container = "container-title"
        case edition = "edition-number"
    }

    var record: Record? {
        guard let title = title?.first?.nonempty, let doi = doi.flatMap(Catalog.normalizeDOI) else { return nil }
        let entryType: String
        switch type {
        case "book", "edited-book", "monograph", "reference-book": entryType = "book"
        case "book-chapter", "book-section", "reference-entry": entryType = "incollection"
        case "journal-article": entryType = "article"
        case "proceedings-article": entryType = "inproceedings"
        case "dissertation": entryType = "phdthesis"
        case "report": entryType = "techreport"
        default: entryType = "misc"
        }
        let locator = Catalog.doiEndpoint(doi).absoluteString
        var source = Source()
        source.type = entryType == "book" ? .textbook : .paper
        source.origin = .discovered
        source.authors = author?.compactMap(\.formatted).joined(separator: " and ") ?? ""
        source.year = (published?.year ?? issued?.year).map(String.init) ?? ""
        source.publisher = publisher ?? ""
        source.edition = edition ?? ""
        source.doi = doi
        source.url = url ?? "https://doi.org/" + doi
        source.abstract = abstract.map(Catalog.markupText) ?? ""
        source.provenance = "Crossref · \(locator)"
        source.confidence = "Publisher-deposited metadata"
        source.bibliography = .init(type: entryType, container: container?.first, volume: volume, issue: issue,
                                    pages: page, editor: editor?.compactMap(\.formatted).joined(separator: " and ").nonempty,
                                    isbn: isbn?.first, issn: issn?.first)
        let licences = (license ?? []).filter { $0.version != "tdm" }
        source.licence = licences.first { $0.version == "vor" }?.url ?? licences.first?.url ?? ""
        source.rights = .unknown
        for candidate in link ?? [] {
            guard candidate.mime?.lowercased() == "application/pdf",
                  candidate.application == nil || candidate.application == "unspecified",
                  let address = candidate.url, let pdf = URL(string: address), CatalogHTTP.isPublicHTTPS(pdf),
                  let version = candidate.version, ["vor", "am"].contains(version),
                  let evidence = licences.first(where: { $0.version == version && $0.isOpen }) else { continue }
            source.openPDF = address
            source.licence = evidence.url ?? ""
            source.rights = .openAccess
            break
        }
        var fields = ["doi", "url", "title", "bibliography"]
        fields += [("authors", source.authors), ("year", source.year), ("publisher", source.publisher),
                   ("edition", source.edition), ("abstract", source.abstract), ("licence", source.licence)]
            .compactMap { field, value in value.isEmpty ? nil : field }
        if source.openPDF != nil { fields += ["openPDF", "rights"] }
        source.catalogEvidence = [.init(fields: fields, locator: locator, basis: .reported)]
        return Catalog.sourceRecord(title: Catalog.markupText(title), source: source)
    }
}

private actor ArXivRequests {
    static let shared = ArXivRequests()
    private var lastStart: ContinuousClock.Instant?
    private var searching = false

    func fetch(_ url: URL) async throws -> CatalogHTTP.Response {
        guard !searching else { throw Problem.message("An arXiv search is still running. Try again after it completes.") }
        searching = true
        defer { searching = false }
        let clock = ContinuousClock()
        if let next = lastStart?.advanced(by: .seconds(3)), next > clock.now { try await clock.sleep(until: next) }
        lastStart = clock.now
        return try await CatalogHTTP.fetch(url, accept: "application/atom+xml", limit: 6 * 1024 * 1024)
    }
}

private final class ArXivFeed: NSObject, XMLParserDelegate {
    private struct Entry {
        var title = ""
        var identifier = ""
        var summary = ""
        var published = ""
        var doi = ""
        var journal = ""
        var authors: [String] = []
        var categories: [String] = []
        var alternate: String?
        var pdf: String?
        var licence: String?

        var record: Record? {
            guard let identifier = Self.arxivURL(identifier, prefix: "/abs/"), let title = title.nonempty else { return nil }
            var source = Source()
            source.origin = .discovered
            source.authors = authors.joined(separator: " and ")
            source.year = String(published.prefix(4))
            source.doi = Catalog.normalizeDOI(doi) ?? ""
            source.url = alternate.flatMap { Self.arxivURL($0, prefix: "/abs/") } ?? identifier
            source.abstract = summary
            source.licence = licence ?? ""
            source.publisher = "arXiv"
            source.bibliography = .init(type: "unpublished", container: journal.nonempty)
            source.provenance = "arXiv · \(identifier)"
            source.confidence = "arXiv repository metadata"
            let eprint = URL(string: identifier)?.path.dropFirst(5)
            let candidate = pdf.flatMap { Self.arxivURL($0, prefix: "/pdf/") }
            if let candidate, let path = URL(string: candidate)?.path.dropFirst(5),
               path == eprint || path == eprint.map({ $0 + ".pdf" }) {
                source.openPDF = candidate
            }
            source.rights = source.openPDF == nil ? .unknown : .openAccess
            var fields = ["title", "url", "publisher"]
            fields += [("authors", source.authors), ("year", source.year), ("doi", source.doi),
                       ("abstract", source.abstract), ("licence", source.licence)]
                .compactMap { field, value in value.isEmpty ? nil : field }
            if source.openPDF != nil { fields += ["openPDF", "rights"] }
            source.catalogEvidence = [.init(fields: fields, locator: identifier, basis: .reported)]
            var record = Catalog.sourceRecord(title: title, source: source)
            record.tags += Array(Set(categories)).sorted()
            return record
        }

        private static func arxivURL(_ text: String, prefix: String) -> String? {
            guard var parts = URLComponents(string: text), parts.host?.lowercased() == "arxiv.org",
                  ["https", "http"].contains(parts.scheme?.lowercased() ?? ""),
                  parts.user == nil, parts.password == nil, parts.port == nil, parts.query == nil,
                  parts.fragment == nil, parts.path.hasPrefix(prefix),
                  String(parts.path.dropFirst(prefix.count)).wholeMatch(
                    of: #/(?:[0-9]{4}\.[0-9]{4,5}|[A-Za-z.-]+\/[0-9]{7})(?:v[0-9]+)?(?:\.pdf)?/#
                  ) != nil else { return nil }
            parts.scheme = "https"
            return parts.url?.absoluteString
        }
    }

    private var entry: Entry?
    private var elements: [String] = []
    private var text = ""
    private(set) var records: [Record] = []
    private(set) var isFeed = false
    private(set) var apiError: String?

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        elements.append(elementName)
        text = ""
        if elements.count == 1 { isFeed = elementName == "feed" }
        if elementName == "entry" { entry = Entry() }
        if elementName == "category", let term = attributes["term"] { entry?.categories.append(term) }
        if elementName == "link", let href = attributes["href"] {
            if attributes["rel"] == "alternate" { entry?.alternate = href }
            if attributes["type"] == "application/pdf", attributes["title"] == "pdf" { entry?.pdf = href }
            if attributes["rel"] == "license" { entry?.licence = href }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        let value = Catalog.oneLine(text)
        switch elementName {
        case "entry":
            if let entry {
                if entry.identifier.contains("/api/errors"), let detail = entry.summary.nonempty {
                    apiError = "arXiv search failed. \(detail.clipped(300))"
                } else if let record = entry.record { records.append(record) }
            }
            entry = nil
        case "title": entry?.title = value
        case "id": entry?.identifier = value
        case "summary": entry?.summary = value
        case "published": entry?.published = value
        case "arxiv:doi": entry?.doi = value
        case "arxiv:journal_ref": entry?.journal = value
        case "arxiv:license": entry?.licence = value
        case "name" where elements.dropLast().last == "author":
            if !value.isEmpty { entry?.authors.append(value) }
        default: break
        }
        elements.removeLast()
        text = ""
    }
}
