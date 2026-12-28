import Foundation

extension Catalog {
    static func importBibliography(
        _ bytes: Data, as format: BibliographyFormat, locator: String, kind: Source.Kind? = nil
    ) throws -> [Record] {
        guard let text = decodeText(bytes) else { throw Problem.message("Save the bibliography as UTF-8 or UTF-16.") }
        let entries: [BibliographicEntry]
        switch format {
        case .bibtex:
            var parser = BibTeXReader(text)
            entries = try parser.read()
        case .ris: entries = try readRIS(text)
        }
        guard !entries.isEmpty else { throw Problem.message("The bibliography contains no source records.") }
        return entries.enumerated().map { index, entry in
            entry.record(locator: "\(format.rawValue) entry \(index + 1) · \(locator)", kind: kind)
        }
    }

    static func export(_ records: [Record], as format: BibliographyFormat) throws -> Data {
        var used = Set<String>()
        return try records.map { record in
            guard case .source(let source) = record.content else {
                throw Problem.message("Select only source records to export references.")
            }
            let key = source.citationKey.nonempty.flatMap { raw -> String? in
                let safe = raw.filter { $0.isASCII && ($0.isLetter || $0.isNumber || "-_:.".contains($0)) }
                return safe.nonempty
            } ?? ("ref-" + record.id.uuidString.lowercased())
            var unique = key
            var attempt = 1
            while !used.insert(unique.lowercased()).inserted {
                unique = key + "-" + record.id.uuidString.lowercased() + "-" + String(attempt)
                attempt += 1
            }
            let entry = BibliographicEntry(record: record, source: source, key: unique)
            switch format {
            case .bibtex: return entry.bibtex
            case .ris: return entry.ris
            }
        }.joined(separator: "\n").utf8Data
    }

    private static func readRIS(_ text: String) throws -> [BibliographicEntry] {
        var entries: [BibliographicEntry] = []
        var values: [(String, String)] = []
        for line in text.split(whereSeparator: \.isNewline) {
            if let match = line.wholeMatch(of: #/([A-Z0-9]{2}) {2}- ?(.*)/#) {
                let key = String(match.output.1)
                let value = String(match.output.2).trimmed
                switch key {
                case "TY":
                    guard values.isEmpty else { throw Problem.message("Every RIS entry needs an ER end marker.") }
                    values = [(key, value)]
                case "ER":
                    guard !values.isEmpty else { throw Problem.message("Every RIS entry needs a TY type marker.") }
                    entries.append(BibliographicEntry(ris: values))
                    values.removeAll()
                default:
                    guard !values.isEmpty else { throw Problem.message("Every RIS entry needs a TY type marker.") }
                    values.append((key, value))
                }
            } else if line.first?.isWhitespace == true, let last = values.indices.last, !line.isEmpty {
                values[last].1 += " " + String(line).trimmed
            } else if !String(line).trimmed.isEmpty {
                throw Problem.message("Invalid RIS line near entry \(entries.count + 1).")
            }
        }
        guard values.isEmpty else { throw Problem.message("Every RIS entry needs an ER end marker.") }
        return entries
    }
}

private struct BibliographicEntry {
    private static let risTypes = [
        "JOUR": "article", "BOOK": "book", "CHAP": "incollection", "CONF": "proceedings",
        "CPAPER": "inproceedings", "THES": "phdthesis", "RPRT": "techreport",
        "UNPB": "unpublished", "ELEC": "online", "GEN": "misc",
    ]

    var type: String
    var key: String
    var values: [String: String]

    init(type: String, key: String, values: [String: String]) {
        self.type = type
        self.key = key
        self.values = values
    }

    init(ris rows: [(String, String)]) {
        let fields = Dictionary(grouping: rows, by: \.0).mapValues { $0.map(\.1) }
        func first(_ keys: String...) -> String? {
            keys.lazy.compactMap { fields[$0]?.first?.nonempty }.first
        }
        let pages = [first("SP"), first("EP")].compactMap { $0 }.joined(separator: "--")
        let serial = first("SN")
        let volumeID = serial?.filter { $0.isNumber || $0 == "X" || $0 == "x" }.count
        type = Self.risTypes[first("TY") ?? ""] ?? "misc"
        key = first("ID") ?? ""
        values = [
            "title": first("TI", "T1", "CT"), "author": (fields["AU"] ?? fields["A1"] ?? []).joined(separator: " and "),
            "year": first("PY", "Y1", "DA"), "publisher": first("PB"), "edition": first("ET"), "doi": first("DO"),
            "url": first("UR"), "abstract": first("AB", "N2"), "license": first("C4"),
            "container": first("JO", "JF", "T2", "J2"), "volume": first("VL"), "number": first("IS"),
            "pages": pages.nonempty, "editor": (fields["ED"] ?? fields["A2"] ?? []).joined(separator: " and "),
            "isbn": first("C1") ?? (volumeID == 10 || volumeID == 13 ? serial : nil),
            "issn": first("C2") ?? (volumeID == 8 ? serial : nil),
            "keywords": (fields["KW"] ?? []).joined(separator: ", "),
        ].compactMapValues { $0?.nonempty }
    }

    init(record: Record, source: Source, key: String) {
        type = source.bibliography?.type ?? (source.type == .textbook ? "book" : source.type == .paper ? "article" : "misc")
        self.key = key
        let container = source.bibliography?.container
        values = [
            "title": record.title, "author": source.authors, "year": source.year, "publisher": source.publisher,
            "edition": source.edition, "doi": source.doi, "url": source.url, "abstract": source.abstract,
            "license": source.licence, "container": container, "volume": source.bibliography?.volume,
            "number": source.bibliography?.issue, "pages": source.bibliography?.pages,
            "editor": source.bibliography?.editor, "isbn": source.bibliography?.isbn, "issn": source.bibliography?.issn,
            "keywords": record.tags.joined(separator: ", "),
        ].compactMapValues { $0?.nonempty }
    }

    func record(locator: String, kind: Source.Kind?) -> Record {
        var source = Source()
        source.citationKey = key
        source.type = kind ?? (["book", "booklet", "manual", "collection"].contains(type) ? .textbook : .paper)
        source.authors = values["author"] ?? ""
        source.year = values["year"].flatMap { $0.firstMatch(of: #/[0-9]{4}/#).map { String($0.output) } } ?? ""
        source.edition = values["edition"] ?? ""
        source.publisher = values["publisher"] ?? ""
        source.doi = values["doi"].flatMap(Catalog.normalizeDOI) ?? ""
        source.url = values["url"] ?? ""
        source.abstract = values["abstract"] ?? ""
        source.licence = values["license"] ?? ""
        source.bibliography = .init(type: type, container: values["container"] ?? values["journal"] ?? values["journaltitle"] ?? values["booktitle"],
                                    volume: values["volume"], issue: values["number"], pages: values["pages"],
                                    editor: values["editor"], isbn: values["isbn"], issn: values["issn"])
        source.rights = .unknown
        source.provenance = locator
        source.catalogEvidence = [.init(fields: values.keys.sorted(), locator: locator, basis: .reported)]
        var record = Catalog.sourceRecord(title: values["title"] ?? key, source: source)
        let keywords = (values["keywords"] ?? "").split(separator: ",").compactMap { String($0).nonempty }
        var seen = Set<String>()
        record.tags = (keywords + record.tags).filter { seen.insert($0.lowercased()).inserted }
        return record
    }

    var bibtex: String {
        let type = type.wholeMatch(of: #/[a-zA-Z][a-zA-Z0-9]*/#) == nil ? "misc" : type
        func escaped(_ input: String) -> String {
            Catalog.oneLine(input).map { character -> String in
                switch character {
                case "\\": return "\\textbackslash{}"
                case "{", "}", "%", "&", "#", "_", "$": return "\\" + String(character)
                default: return String(character)
                }
            }.joined()
        }
        let keys = ["title", "author", "year", "edition", "editor", "container", "publisher", "volume", "number",
                    "pages", "isbn", "issn", "doi", "url", "abstract", "license", "keywords"]
        let rows = keys.compactMap { field -> String? in
            guard let value = values[field] else { return nil }
            let label = field == "container" ? (type == "article" ? "journal" : "booktitle") : field
            return "  \(label) = {\(escaped(value))}"
        }
        return "@\(type){\(key),\n" + rows.joined(separator: ",\n") + "\n}\n"
    }

    var ris: String {
        let type = Self.risTypes.first(where: { $0.value == type })?.key ?? "GEN"
        let pairs = [("TI", "title"), ("PY", "year"), ("ET", "edition"), ("T2", "container"), ("PB", "publisher"),
                     ("VL", "volume"), ("IS", "number"), ("DO", "doi"), ("UR", "url"), ("AB", "abstract"), ("C4", "license")]
        let simple = pairs.compactMap { tag, field in values[field].map { (tag, $0) } }
        let authors = (values["author"] ?? "").components(separatedBy: " and ").compactMap(\.nonempty).map { ("AU", $0) }
        let editors = (values["editor"] ?? "").components(separatedBy: " and ").compactMap(\.nonempty).map { ("ED", $0) }
        let keywords = (values["keywords"] ?? "").split(separator: ",").compactMap { String($0).nonempty }.map { ("KW", $0) }
        let pages = (values["pages"] ?? "").components(separatedBy: "--").compactMap(\.nonempty)
        let pagination = [("SP", pages.first), ("EP", pages.count > 1 ? pages.last : nil)]
            .compactMap { tag, value in value.map { (tag, $0) } }
        let serial = [("SN", values["isbn"] ?? values["issn"]), ("C1", values["isbn"]), ("C2", values["issn"])]
            .compactMap { tag, value in value.map { (tag, $0) } }
        return ([("TY", type), ("ID", key)] + simple + authors + editors + pagination + serial + keywords + [("ER", "")])
            .map { "\($0.0)  - \(Catalog.oneLine($0.1))\n" }.joined()
    }
}

private struct BibTeXReader {
    private let text: String
    private var index: String.Index
    private var macros = [
        "jan": "January", "feb": "February", "mar": "March", "apr": "April", "may": "May", "jun": "June",
        "jul": "July", "aug": "August", "sep": "September", "oct": "October", "nov": "November", "dec": "December",
    ]

    init(_ text: String) {
        self.text = text
        index = text.startIndex
    }

    mutating func read() throws -> [BibliographicEntry] {
        var entries: [BibliographicEntry] = []
        while let character = peek {
            if character == "%" {
                _ = take { !$0.isNewline }
                continue
            }
            guard character == "@" else {
                advance()
                continue
            }
            advance()
            let type = label().lowercased()
            skipSpace()
            guard let open = peek, open == "{" || open == "(" else { throw invalid }
            advance()
            let close: Character = open == "{" ? "}" : ")"
            if type == "comment" {
                _ = try group(ending: close)
            } else if type == "preamble" {
                _ = try value(until: close)
                skipSpace()
                guard consume(close) else { throw invalid }
            } else if type == "string" {
                let name = label().lowercased()
                skipSpace()
                guard !name.isEmpty, consume("=") else { throw invalid }
                macros[name] = try value(until: close)
                skipSpace()
                _ = consume(",")
                skipSpace()
                guard consume(close) else { throw invalid }
            } else {
                let key = take { $0 != "," && $0 != close }.trimmed
                guard !type.isEmpty, !key.isEmpty else { throw invalid }
                var fields: [String: String] = [:]
                if consume(",") {
                    skipSpace()
                    while peek != close {
                        let name = label().lowercased()
                        skipSpace()
                        guard !name.isEmpty, consume("=") else { throw invalid }
                        fields[name] = try value(until: close)
                        skipSpace()
                        if !consume(",") { break }
                        skipSpace()
                    }
                }
                guard consume(close) else { throw invalid }
                entries.append(BibliographicEntry(type: type, key: key, values: fields))
            }
        }
        return entries
    }

    private var peek: Character? { index == text.endIndex ? nil : text[index] }
    private var invalid: Problem { .message("Invalid BibTeX near character \(text.distance(from: text.startIndex, to: index) + 1).") }
    private mutating func advance() { text.formIndex(after: &index) }

    private mutating func consume(_ character: Character) -> Bool {
        guard peek == character else { return false }
        advance()
        return true
    }

    private mutating func take(_ predicate: (Character) -> Bool) -> String {
        let start = index
        while let character = peek, predicate(character) { advance() }
        return String(text[start..<index])
    }

    private mutating func skipSpace() {
        while let character = peek {
            if character.isWhitespace { advance() }
            else if character == "%" { _ = take { !$0.isNewline } }
            else { break }
        }
    }

    private mutating func label() -> String {
        skipSpace()
        return take { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }

    private mutating func value(until close: Character) throws -> String {
        var parts: [String] = []
        repeat {
            skipSpace()
            if consume("{") { parts.append(try group(ending: "}")) }
            else if consume("\"") { parts.append(try group(ending: "\"")) }
            else {
                let key = take { !$0.isWhitespace && $0 != "#" && $0 != "," && $0 != close }
                guard !key.isEmpty else { throw invalid }
                parts.append(macros[key.lowercased()] ?? key)
            }
            skipSpace()
        } while consume("#")
        return Catalog.oneLine(parts.joined())
    }

    private mutating func group(ending close: Character) throws -> String {
        var result = ""
        var braces = 0
        var parentheses = 0
        while let character = peek {
            advance()
            if character == close, braces == 0, parentheses == 0 { return result }
            if character == "\\", let next = peek {
                if "{}%&#_$".contains(next) {
                    result.append(next)
                    advance()
                } else if text[index...].hasPrefix("textbackslash{}") {
                    text.formIndex(&index, offsetBy: "textbackslash{}".count)
                    result.append("\\")
                } else {
                    result.append(character)
                    result.append(next)
                    advance()
                }
            } else if character == "{" {
                braces += 1
            } else if character == "}", braces > 0 {
                braces -= 1
            } else if close == ")", character == "(" {
                parentheses += 1
            } else if close == ")", character == ")" {
                parentheses -= 1
            } else {
                result.append(character)
            }
        }
        throw invalid
    }
}
