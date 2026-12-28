import Foundation

struct MSCEntry: Identifiable, Hashable, Sendable {
    var id: String { code }
    let code: String
    let title: String
    let description: String

    var parentCode: String? {
        if code.hasSuffix("-XX") { return nil }
        if code.hasSuffix("xx") || code.contains("-") { return String(code.prefix(2)) + "-XX" }
        return String(code.prefix(3)) + "xx"
    }
}

struct MSCCatalog: Sendable {
    static let source = URL(string: "https://msc2020.org/MSC_2020.csv")!
    static let attribution = "Mathematics Subject Classification 2020, Mathematical Reviews and zbMATH · CC BY-NC-SA 4.0"
    static let licence = URL(string: "https://creativecommons.org/licenses/by-nc-sa/4.0/")!
    static let scheme = "MSC2020"
    let entries: [MSCEntry]

    private let byCode: [String: MSCEntry]
    private let titles: [Set<String>]
    private let wordFrequency: [String: Int]

    static func load(refresh: Bool = false) async throws -> MSCCatalog {
        let files = FileManager.default
        let folder = try files.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("org.formalith.catalog", isDirectory: true)
        let cache = folder.appendingPathComponent("MSC2020.tsv")
        if !refresh, let bytes = try? Data(contentsOf: cache), let catalog = try? MSCCatalog(data: bytes) {
            return catalog
        }
        let response = try await CatalogHTTP.fetch(source, accept: "text/tab-separated-values, text/csv, */*;q=0.1",
                                                   limit: 4 * 1024 * 1024)
        let catalog = try MSCCatalog(data: response.data)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try response.data.write(to: cache, options: .atomic)
        return catalog
    }

    init(data: Data) throws {
        guard data.count <= 4 * 1024 * 1024 else {
            throw Problem.message("The MSC2020 catalog exceeds 4 MB.")
        }
        let text = Catalog.decodeText(data) ?? String(decoding: data.map(UInt16.init), as: UTF16.self)
        let rows = try Self.parseTable(text)
        guard rows.first == ["code", "text", "description"] else {
            throw Problem.message("The MSC2020 table has an unexpected header.")
        }
        var indexed: [String: MSCEntry] = [:]
        for row in rows.dropFirst() {
            guard row.count == 3, let code = row.first,
                  code.wholeMatch(of: #/[0-9]{2}(?:-(?:[0-9]{2}|XX)|[A-Z](?:xx|[0-9]{2}))/#) != nil,
                  !row[1].trimmed.isEmpty, indexed[code.lowercased()] == nil else {
                throw Problem.message("The MSC2020 catalog contains an invalid or duplicate classification.")
            }
            indexed[code.lowercased()] = MSCEntry(code: code, title: row[1], description: row[2])
        }
        guard !indexed.isEmpty else { throw Problem.message("The MSC2020 catalog is empty.") }
        byCode = indexed
        entries = indexed.values.sorted { $0.code < $1.code }
        titles = entries.map { Set(Self.keywords($0.title)) }
        var frequencies: [String: Int] = [:]
        for words in titles {
            for word in words { frequencies[word, default: 0] += 1 }
        }
        wordFrequency = frequencies
    }

    subscript(code: String) -> MSCEntry? { byCode[code.trimmed.lowercased()] }

    func search(_ query: String, limit: Int = 30) -> [MSCEntry] {
        guard limit > 0 else { return [] }
        guard let input = query.nonempty else { return Array(entries.filter { $0.parentCode == nil }.prefix(limit)) }
        if let exact = self[input] { return [exact] }
        let queryWords = Set(Catalog.words(input))
        let codePrefix = input.lowercased()
        let phrase = Catalog.words(input).joined(separator: " ")
        let matches = entries.compactMap { entry -> (MSCEntry, Int)? in
            if entry.code.lowercased().hasPrefix(codePrefix) { return (entry, 4) }
            let title = Catalog.words(entry.title)
            if !phrase.isEmpty, title.joined(separator: " ").contains(phrase) { return (entry, 3) }
            if !queryWords.isEmpty, queryWords.isSubset(of: Set(title)) { return (entry, 2) }
            if !queryWords.isEmpty, queryWords.isSubset(of: Set(Catalog.words(entry.description))) { return (entry, 1) }
            return nil
        }
        return matches.sorted { $0.1 == $1.1 ? $0.0.code < $1.0.code : $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    func suggest(for record: Record, limit: Int = 5) -> [MSCEntry] {
        guard limit > 0, case .source(let source) = record.content else { return [] }
        let title = Set(Self.keywords(record.title))
        let supporting = Set(Self.keywords(source.abstract + " " + record.tags.joined(separator: " ")))
        let ranked = zip(entries, titles).compactMap { entry, words -> (MSCEntry, Double)? in
            let inTitle = words.intersection(title)
            let inSupport = words.intersection(supporting).subtracting(inTitle)
            guard !inTitle.isEmpty || inSupport.count >= 2,
                  inTitle.count + inSupport.count >= min(2, words.count) else { return nil }
            func weight(_ words: Set<String>) -> Double {
                words.sorted().reduce(0) { result, word in
                    result + log(1 + Double(entries.count) / Double(wordFrequency[word, default: 1]))
                }
            }
            let score = (3 * weight(inTitle) + weight(inSupport)) / sqrt(Double(max(1, words.count)))
            return (entry, score)
        }
        return ranked.sorted { $0.1 == $1.1 ? $0.0.code < $1.0.code : $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    private static let stopwords: Set<String> = [
        "about", "applications", "aspects", "associated", "chapter", "general", "including",
        "mathematical", "mathematics", "methods", "other", "problems", "systems", "theory", "with",
    ]

    private static func keywords(_ text: String) -> [String] {
        Catalog.words(text).filter { $0.count >= 4 && !stopwords.contains($0) }
    }

    private static func parseTable(_ text: String) throws -> [[String]] {
        enum State { case start, plain, quoted, quote }
        var state = State.start
        var field = ""
        var row: [String] = []
        var rows: [[String]] = []
        func endField() {
            row.append(field)
            field = ""
            state = .start
        }
        func endLine() {
            endField()
            if row != [""] { rows.append(row) }
            row = []
        }
        for character in text {
            switch state {
            case .quoted:
                if character == "\"" { state = .quote }
                else { field.append(character) }
            case .quote:
                if character == "\"" { field.append(character); state = .quoted }
                else if character == "\t" { endField() }
                else if character.isNewline { endLine() }
                else { throw Problem.message("The MSC2020 table has an invalid quoted field.") }
            case .plain, .start:
                if character == "\t" { endField() }
                else if character.isNewline { endLine() }
                else if character == "\"", state == .start { state = .quoted }
                else { field.append(character); state = .plain }
            }
        }
        guard state != .quoted else { throw Problem.message("The MSC2020 table has an unfinished quoted field.") }
        if !row.isEmpty || state != .start { endLine() }
        return rows
    }
}
