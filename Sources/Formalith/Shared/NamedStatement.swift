import Foundation

struct NamedStatement {
    let name: String
    let heading: String
    let range: Range<String.Index>

    private static let namePattern = #/(?i)\b(definition|def\.|lemma|lem\.|theorem|thm\.|proposition|prop\.|corollary|cor\.|example|exercise|question|problem|remark)[\t ]+(\d+(?:\.\d+)*)\b/#
    private static let headingEnd = #/(?:[ \t]+\([^\n)]{1,128}\))?(?:[.:](?!\d)|\*{1,2}(?=[.: \t]|$)|$)/#
    private static let kinds = ["def.": "definition", "lem.": "lemma", "thm.": "theorem",
                                "prop.": "proposition", "cor.": "corollary"]

    static func key(_ name: String) -> String? {
        guard let match = name.prefixMatch(of: namePattern) else { return nil }
        let kind = match.1.lowercased()
        return (kinds[kind] ?? kind) + " " + match.2
    }

    static func statementText(_ text: String) -> (key: String, body: String)? {
        let start = text.drop(while: { $0.isWhitespace || $0 == "*" || $0 == "#" })
        guard let match = start.prefixMatch(of: namePattern), let name = key(String(match.0)) else { return nil }
        let tail = start[match.range.upperBound...]
        if let end = tail.prefixMatch(of: headingEnd),
           tail[end.range.upperBound...].allSatisfy({ $0.isWhitespace || ".*:".contains($0) }) {
            return (name, "")
        }
        let body = tail.drop(while: { ".*:".contains($0) })
        return (name, body.split(whereSeparator: \.isWhitespace).joined(separator: " "))
    }

    static func mentions(_ text: String) -> [String: Set<String>] {
        var values: [String: Set<String>] = [:]
        for match in text.matches(of: namePattern).prefix(80) {
            let name = String(match.0)
            if let id = key(name) { values[id, default: []].insert(name) }
        }
        return values
    }

    static func find(in text: String) -> [Self] {
        var headings: [(name: String, heading: String, range: Range<String.Index>)] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let content = line.drop(while: \.isWhitespace)
            let start = content.drop(while: { $0.isWhitespace || $0 == "*" || $0 == "#" })
            guard let match = start.prefixMatch(of: namePattern),
                  let end = start[match.range.upperBound...].prefixMatch(of: headingEnd) else { continue }
            let heading = String(text[match.range.lowerBound..<end.range.upperBound])
            headings.append((String(match.0), heading, content.startIndex..<end.range.upperBound))
        }
        return headings.enumerated().map { index, entry in
            let limit = index + 1 < headings.count ? headings[index + 1].range.lowerBound : text.endIndex
            let body = text[entry.range.upperBound..<limit]
            let proof = body.firstMatch(of: #/(?i)(?:^|\s)[*# ]*(?:proof(?: of [^\n.:]{1,80})?|demonstration|solution)(?:[.:]|\*\*?[.:]?)(?=\s|\*|$)/#)
            let section = body.firstMatch(of: #/\n(?:\#{1,6}[ \t]+|\d+(?:\.\d+)*\.[ \t]+\p{Lu}[^\n]{1,96}[\p{L}?](?=\n|$))/#)
            var end = min(proof?.range.lowerBound ?? limit, section?.range.lowerBound ?? limit)
            while end > entry.range.upperBound && text[text.index(before: end)].isWhitespace {
                end = text.index(before: end)
            }
            return Self(name: entry.name, heading: entry.heading, range: entry.range.lowerBound..<end)
        }
    }

    static func unique(in text: String, matching quote: String) throws -> Self? {
        let key = key(quote)
        let matches = find(in: text).filter { key == nil || Self.key($0.name) == key }
        if key != nil, matches.count > 1 {
            throw Problem.message("This name appears twice. Open the note to check the statement.")
        }
        guard matches.count == 1, let statement = matches.first else { return nil }
        if key == nil {
            guard text[..<statement.range.lowerBound].allSatisfy(\.isWhitespace),
                  quote.isEmpty || text[statement.range].contains(quote) else { return nil }
        }
        return statement
    }

    static func passage(_ quote: String, in text: String) -> Range<String.Index>? {
        guard !quote.isEmpty else { return nil }
        if let match = quote.prefixMatch(of: namePattern) {
            let suffix = quote[match.range.upperBound...]
            if suffix.isEmpty || suffix == "." || suffix == ":" {
                let statements = find(in: text).filter { key($0.name) == key(quote) }
                return statements.count == 1 ? statements[0].range : nil
            }
            if let range = excerpt(for: quote, in: text) { return range }
        }
        guard let exact = text.range(of: quote),
              text[exact.upperBound...].range(of: quote) == nil else { return nil }
        return exact
    }

    static func excerpt(for heading: String, in text: String) -> Range<String.Index>? {
        let matches = find(in: text).filter { $0.heading == heading }
        return matches.count == 1 ? matches[0].range : nil
    }
}
