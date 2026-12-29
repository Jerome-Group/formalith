import Foundation
import PDFKit
import Vault

enum Catalog {
    enum Provider: String, CaseIterable, Identifiable, Sendable {
        case crossref = "Crossref"
        case arxiv = "arXiv"
        var id: String { rawValue }
    }

    enum BibliographyFormat: String, CaseIterable, Identifiable, Sendable {
        case bibtex = "BibTeX"
        case ris = "RIS"
        var id: String { rawValue }
        var fileExtension: String { self == .bibtex ? "bib" : "ris" }
    }

    static func importFile(_ url: URL, into vault: Vault, kind: Source.Kind? = nil) throws -> [Record] {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size <= 200 * 1024 * 1024 else {
            throw Problem.message("Choose a regular source file up to 200 MB.")
        }
        let ext = url.pathExtension.lowercased()
        let format: BibliographyFormat? = ext == "bib" || ext == "bibtex" ? .bibtex : ext == "ris" ? .ris : nil
        let maxSize = format == nil ? 200 * 1024 * 1024 : 4 * 1024 * 1024
        guard size <= maxSize else { throw Problem.message("Choose a bibliography up to 4 MB.") }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var data = Data()
        data.reserveCapacity(size)
        while let part = try file.read(upToCount: 1024 * 1024), !part.isEmpty {
            guard data.count <= maxSize - part.count else { throw Problem.message("The source file exceeds the size limit.") }
            data.append(part)
        }
        guard data.count == size else { throw Problem.message("The source file changed during import. Try again.") }

        if let format {
            let locator = "\(url.lastPathComponent) · SHA-256 \(data.digest)"
            let records = try importBibliography(data, as: format, locator: locator, kind: kind)
            try records.forEach { try $0.validate() }
            let asset = try vault.put(data)
            return records.map { record in
                var result = record
                if case .source(var source) = record.content {
                    source.citationAsset = asset
                    result.content = .source(source)
                }
                return result
            }
        }

        let filename = url.lastPathComponent
        let fallback = url.deletingPathExtension().lastPathComponent
        let locator = "\(filename) · SHA-256 \(data.digest)"
        var source = Source()
        var title = fallback
        source.filename = filename
        source.rights = .unknown
        source.provenance = "Local import · \(locator)"
        source.catalogEvidence = [.init(fields: ["filename", "original"], locator: locator, basis: .observed)]
        if ext == "pdf" {
            title = try readPDF(data, into: &source, fallback: fallback, locator: locator)
        } else {
            let plain = ["md", "markdown", "txt", "tex", "ltx", "typ", "rst"]
            let opaque = ["epub", "djvu", "djv", "docx", "odt", "ps", "rtf", "html", "htm"]
            guard (plain + opaque).contains(ext) else {
                throw Problem.message("Choose a PDF, scholarly text or document, BibTeX, or RIS file.")
            }
            if plain.contains(ext) {
                let preview = Data(data.prefix(65_536))
                let excerpt = decodeText(preview) ?? String(decoding: preview, as: UTF8.self)
                let header = textHeader(excerpt, format: ext)
                title = header.title ?? fallback
                source.authors = header.author ?? ""
                source.doi = uniqueDOI(in: String(excerpt.prefix(3_000))) ?? ""
                let fields = [(header.title, "title"), (header.author, "authors"), (source.doi.nonempty, "doi")]
                    .compactMap { $0.0 == nil ? nil : $0.1 }
                if !fields.isEmpty {
                    source.catalogEvidence?.append(.init(fields: fields, locator: "Opening text · \(locator)", basis: .inferred))
                }
            }
        }
        let sample = title + " " + source.abstract + " " + fallback
        source.type = kind ?? inferredKind(sample)
        source.catalogEvidence?.append(.init(fields: ["type"], locator: kind == nil ? "Title and filename heuristics v2" : "Import selection",
                                             basis: kind == nil ? .inferred : .observed))
        var record = sourceRecord(title: title, source: source)
        try record.validate()
        source.original = try vault.put(data)
        record.content = .source(source)
        return [record]
    }

    static func exportFilename(for record: Record) throws -> String {
        guard case .source(let source) = record.content, source.original != nil else {
            throw Problem.message("Attach an original before exporting a source file.")
        }
        guard source.ruleVersion == 1 else { throw Problem.message("Unsupported source naming rule.") }
        let ext = (source.filename as NSString).pathExtension.lowercased()
        let suffix = !ext.isEmpty && ext.count <= 10 && ext.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
            ? "." + ext : ""
        return [slug(source.type.rawValue, maxLength: 16), slug(record.title, maxLength: 64),
                "v1", record.id.uuidString.lowercased()].joined(separator: "_") + suffix
    }

    static func readPDF(_ bytes: Data, into source: inout Source, fallback: String, locator: String) throws -> String {
        guard bytes.prefix(1024).range(of: Data("%PDF-".utf8)) != nil,
              let pdf = PDFDocument(data: bytes), !pdf.isLocked, pdf.pageCount > 0 else {
            throw Problem.message("The PDF is damaged, empty, or password protected.")
        }
        guard pdf.pageCount <= 1_000_000 else { throw Problem.message("The PDF has too many pages.") }
        source.pages = pdf.pageCount
        let attributes = pdf.documentAttributes ?? [:]
        let title = (attributes[PDFDocumentAttribute.titleAttribute] as? String)?.nonempty
        source.authors = (attributes[PDFDocumentAttribute.authorAttribute] as? String)?.nonempty ?? ""
        let metadata = attributes.values.compactMap { $0 as? String }.joined(separator: "\n")
        let metadataDOI = uniqueDOI(in: metadata)
        source.doi = metadataDOI ?? uniqueDOI(in: String((pdf.page(at: 0)?.string ?? "").prefix(2_000))) ?? ""
        let structure = PDFStructure(pdf)
        source.printedPages = structure.labels
        let outline = outlineUnits(pdf)
        source.units = structure.units(outline: outline, count: pdf.pageCount)
        if structure.labels != nil {
            source.catalogEvidence?.append(.init(fields: ["printedPages"], locator: "PDF labels and recurring page numbers", basis: .inferred))
        }
        if source.units.isEmpty {
            source.units = [SourceUnit(title: "Whole document", first: 1, last: pdf.pageCount)]
        }
        var observed = ["pages"]
        if title != nil { observed.append("title") }
        if !source.authors.isEmpty { observed.append("authors") }
        source.catalogEvidence?.append(.init(fields: observed, locator: "PDF document properties · \(locator)", basis: .observed))
        let unitBasis = outline.isEmpty ? "Numbered headings or whole document" : "PDF destinations and heading positions"
        source.catalogEvidence?.append(.init(fields: ["units"], locator: unitBasis, basis: .inferred))
        if metadataDOI != nil {
            source.catalogEvidence?.append(.init(fields: ["doi"], locator: "PDF document properties · \(locator)", basis: .observed))
        } else if !source.doi.isEmpty {
            source.catalogEvidence?.append(.init(fields: ["doi"], locator: "First PDF page · \(locator)", basis: .inferred))
        }
        let generic = ["main", "paper", "untitled", "document", "output", "download"]
        if generic.contains((title ?? fallback).lowercased()), let opening = structure.openingTitle {
            source.catalogEvidence?.append(.init(fields: ["title"], locator: "Opening lines of PDF page 1", basis: .inferred))
            return opening
        }
        return title ?? fallback
    }

    private static func outlineUnits(_ pdf: PDFDocument) -> [SourceUnit] {
        guard let root = pdf.outlineRoot else { return [] }
        func visit(_ parent: PDFOutline, depth: Int, ancestorLabel: String, inheritedEnd: Int) -> [SourceUnit] {
            guard depth < 16 else { return [] }
            let children = (0..<min(parent.numberOfChildren, 2_000)).compactMap { parent.child(at: $0) }
            let destinations: [Int?] = children.map { child in
                guard let page = (child.destination ?? (child.action as? PDFActionGoTo)?.destination)?.page else { return nil }
                let index = pdf.index(for: page)
                guard (0..<pdf.pageCount).contains(index) else { return nil }
                return index + 1
            }
            var units: [SourceUnit] = []
            for (index, child) in children.enumerated() {
                if let first = destinations[index] {
                    let following = destinations.dropFirst(index + 1).compactMap { $0 }.first { $0 > first }
                    let last = max(first, min(inheritedEnd, (following ?? (inheritedEnd + 1)) - 1))
                    let label = child.label?.nonempty ?? "Section"
                    let title = ancestorLabel.isEmpty ? label : ancestorLabel + " › " + label
                    units.append(SourceUnit(title: title, first: first, last: last))
                    units += visit(child, depth: depth + 1, ancestorLabel: title, inheritedEnd: last)
                } else {
                    units += visit(child, depth: depth + 1, ancestorLabel: ancestorLabel, inheritedEnd: inheritedEnd)
                }
                if units.count >= 4_000 { return Array(units.prefix(4_000)) }
            }
            return units
        }
        return visit(root, depth: 0, ancestorLabel: "", inheritedEnd: pdf.pageCount)
    }

    static func sourceRecord(title: String, source: Source) -> Record {
        var record = Record(title: title.nonempty ?? "Untitled source", content: .source(source))
        if record.title.count >= 2_000 { record.title = record.title.clipped(1_998) }
        record.tags = suggestedTags(for: record)
        if !record.tags.isEmpty {
            var source = source
            source.catalogEvidence = (source.catalogEvidence ?? []) + [
                .init(fields: ["tags"], locator: "Title and abstract tag rules v1", basis: .inferred),
            ]
            record.content = .source(source)
        }
        return record
    }

    static func suggestedTags(for record: Record) -> [String] {
        guard case .source(let source) = record.content else { return [] }
        let sample = " " + words(record.title + " " + source.abstract).joined(separator: " ") + " "
        let topics: [(String, [String])] = [
            ("algebra", ["algebra", "rings", "modules", "group theory"]),
            ("number theory", ["number theory", "arithmetic", "elliptic curves", "prime numbers"]),
            ("geometry", ["geometry", "geometric", "manifold", "manifolds"]),
            ("topology", ["topology", "topological", "homotopy", "homology"]),
            ("analysis", ["analysis", "fourier", "differential equations", "harmonic"]),
            ("combinatorics", ["combinatorial", "combinatorics", "graph theory"]),
            ("probability", ["probability", "stochastic", "random"]),
            ("logic", ["formal proof", "theorem proving", "logic", "type theory"]),
        ]
        return topics.filter { topic in topic.1.contains { sample.contains(" " + $0 + " ") } }.map(\.0)
    }

    static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    static func uniqueDOI(in text: String) -> String? {
        let matches = text.matches(of: #/10\.[0-9]{4,9}\/[^\s"<>\[\]{}]+/#)
        let values = Set(matches.compactMap { normalizeDOI(String($0.output)) })
        return values.count == 1 ? values.first : nil
    }

    static func normalizeDOI(_ value: String) -> String? {
        var text = value.trimmed
        if let url = URLComponents(string: text), ["doi.org", "dx.doi.org"].contains(url.host?.lowercased() ?? "") {
            text = String(url.path.drop(while: { $0 == "/" }))
        } else if text.lowercased().hasPrefix("doi:") {
            text = String(text.dropFirst(4)).trimmed
        }
        while let last = text.last {
            if ".,;:".contains(last) || (last == ")" && text.filter { $0 == ")" }.count > text.filter { $0 == "(" }.count) {
                text.removeLast()
            } else { break }
        }
        guard text.count <= 512, text.wholeMatch(of: #/10\.[0-9]{4,9}\/[^\s"<>\[\]{}]+/#) != nil,
              text.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        return text.lowercased()
    }

    static func oneLine(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    static func decodeText(_ data: Data) -> String? {
        if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) {
            return String(data: data, encoding: .utf16)
        }
        return String(data: data, encoding: .utf8).map {
            $0.first == "\u{FEFF}" ? String($0.dropFirst()) : $0
        }
    }

    private static func inferredKind(_ title: String) -> Source.Kind {
        let text = " " + words(title).joined(separator: " ") + " "
        if text.contains(" syllabus ") { return .syllabus }
        if text.contains(" lecture notes ") || text.contains(" lectures on ") ||
            (text.contains(" chapter ") && text.contains(" notes ")) { return .lecture }
        if text.contains(" textbook ") { return .textbook }
        return .paper
    }

    private static func textHeader(_ text: String, format ext: String) -> (title: String?, author: String?) {
        switch ext {
        case "tex", "ltx":
            let title = text.firstMatch(of: #/\\title(?:\[[^\]]*\])?\s*\{([^{}]+)\}/#).map { oneLine(String($0.output.1)) }
            let author = text.firstMatch(of: #/\\author(?:\[[^\]]*\])?\s*\{([^{}]+)\}/#).map { oneLine(String($0.output.1)) }
            return (title, author)
        case "md", "markdown":
            let title = text.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("# ") })
            return (title.flatMap { String($0.dropFirst(2)).nonempty }, nil)
        default:
            return (nil, nil)
        }
    }

    private static func slug(_ text: String, maxLength: Int) -> String {
        let clean = String(words(text).joined(separator: "-").prefix(maxLength))
        return clean.trimmingCharacters(in: CharacterSet(charactersIn: "-")).nonempty ?? "source"
    }
}
