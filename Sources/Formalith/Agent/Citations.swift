import Foundation

struct CitationIndex {
    struct Entry {
        var item: Saved
        var ref: Reference
    }

    private var keys: [String: Entry] = [:]
    private var entries: [Entry] = []
    private var results: [InlineLink] = []
    private var readings: [Reference: String] = [:]

    private let allowsKeySuffixes: Bool

    init(_ records: [Saved] = [], allowsKeySuffixes: Bool = true) {
        self.allowsKeySuffixes = allowsKeySuffixes
        for item in records { add(item, at: item.ref) }
    }

    mutating func add(_ item: Saved, at ref: Reference, key: String? = nil, passage: String? = nil) {
        guard item.kind != .proposal, item.contains(ref) else { return }
        let entry = Entry(item: item, ref: ref)
        if let key { keys[key] = entry }
        if let passage, let page = ref.page, item.kind == .source {
            let position = item.reference(page: page)
            if (readings[position]?.count ?? 0) < passage.count { readings[position] = passage }
        }
        if !entries.contains(where: { $0.ref == ref }) { entries.append(entry) }
    }

    func issuedPassage(_ token: String) throws -> Reference {
        guard let key = token.wholeMatch(of: #/\[\[([RT]\d{1,4})\]\]/#),
              let entry = keys[String(key.1)] else {
            throw Problem.message("Use an issued [[R1]] or [[T1]] key without a suffix, or search_workspace by title.")
        }
        return entry.ref
    }

    func exact(_ token: String) throws -> Reference {
        var lookup = self
        guard token.hasPrefix("[["), token.hasSuffix("]]"),
              let ref = lookup.links(in: token)?.first(where: { $0.text == token })?.resolved else {
            throw Problem.message("Choose one exact citation key from the current evidence.")
        }
        return ref
    }

    mutating func bind(_ body: inout String) -> [InlineLink]? {
        guard var links = links(in: body) else { return nil }
        var normalized = false
        for link in links {
            guard allowsKeySuffixes, let invalid = link.unverifiedSection, let entry = keys[invalid.key],
                  link.inspectedPage(entry.ref, in: entry.item) else { continue }
            body = body.replacingOccurrences(of: link.text, with: "[[\(invalid.key)]]")
            normalized = true
        }
        if normalized { links = self.links(in: body) ?? [] }
        body = links.displayText(body)
        return links.filter { body.contains($0.text) }
    }

    mutating func links(in body: String) -> [InlineLink]? {
        results = []
        let text = String(body.prefix(100_000))
        for token in text.matches(of: #/\[\[([RTH]\d{1,4})(?::p(\d{1,6}))?(?::s(\d+(?:\.\d+)*))?(?::b(\d{1,4}))?\]\]/#).prefix(64) {
            let key = String(token.1)
            let mark = String(token.0)
            guard let entry = keys[key], allowsKeySuffixes || mark == "[[\(key)]]" else {
                record(mark, label: "Unknown reference", targets: [])
                continue
            }
            let item = entry.item
            let references: [Reference]
            if token.2 != nil || token.3 != nil {
                references = token.4 == nil ? pageTargets(item, number: token.2.flatMap { Int($0) },
                    physical: true, section: token.3.map(String.init)) : []
            } else if let raw = token.4, let n = Int(raw) {
                if let blocks = item.record.content.note?.blocks, blocks.indices.contains(n - 1) {
                    references = [item.reference(block: blocks[n - 1].id)]
                } else { references = [] }
            } else {
                references = [item.preciseTarget(entry.ref)]
            }
            let label: String
            if item.kind == .source, let raw = token.2 {
                let page = references.first?.locator ?? "PDF \(raw)"
                let section = token.3.map { " · §" + $0 } ?? ""
                label = item.title.clipped(44) + " · " + page + section
            } else { label = references.first.map { item.caption(for: $0) } ?? item.title }
            record(mark, label: label.clipped(92), targets: references)
        }
        bindStatements(in: text)
        let statements = results.filter { NamedStatement.key($0.text) != nil }
        var sources = Set<Reference>()
        for entry in entries {
            let item = entry.item
            if item.kind == .source, !sources.insert(item.ref).inserted { continue }
            if let project = item.record.content.project, project.language == .lean,
               let name = project.declaration.nonempty, name.count >= 3, text.contains(name) {
                record(name, label: name, targets: item.declarationTargets)
            }
            guard item.title.count >= 5, item.title.count <= 240, text.localizedCaseInsensitiveContains(item.title) else { continue }
            var rest = text[...]
            for _ in 0..<8 {
                guard let match = rest.range(of: item.title, options: .caseInsensitive) else { break }
                let title = String(rest[match])
                rest = text[match.upperBound...]
                let suffix = rest.drop(while: { "*_\u{60}".contains($0) })
                if item.kind == .source,
                   let locator = suffix.prefix(80).prefixMatch(of: #/[\s,·:—–]*((?:PDF\s*)?)(?:pp?\.?|[Pp]age)\s*(\d{1,6})(?:[\s,·:—–]*(?:§|[Ss]ection)\s*(\d+(?:\.\d+)*))?/#) {
                    let name = rest.startIndex == suffix.startIndex ? title + String(locator.0) : title
                    let refs = pageTargets(item, number: Int(locator.2), physical: !locator.1.isEmpty, section: locator.3.map(String.init))
                    record(name, label: name, targets: refs)
                } else {
                    let matchesStatement = statements.contains { statement in
                        statement.text == title && statement.targets.contains { $0.record == item.id && $0.revision == item.revision }
                    }
                    if !matchesStatement {
                        // A bare chat title names the discussion. Only an issued key identifies a turn.
                        let ref = item.kind == .source || item.kind == .conversation ? item.ref : item.preciseTarget(entry.ref)
                        record(title, label: title, targets: [ref])
                    }
                }
            }
        }
        return results.isEmpty ? nil : results.sorted { $0.text.count > $1.text.count }
    }

    private func pageTargets(_ item: Saved, number: Int?, physical: Bool, section: String?) -> [Reference] {
        let known = item.pageTargets(number: number, physical: physical, section: section)
        guard known.isEmpty, let section, let number, let source = item.record.content.source,
              !source.units.contains(where: { $0.sectionNumber == section }) else { return known }
        let pages = physical ? [number] : source.positions(printed: String(number))
        guard pages.count == 1, let page = pages.first, let text = readings[item.reference(page: page)] else { return [] }
        let parent = section.split(separator: ".").dropLast().joined(separator: ".")
        let sections = source.units.filter { $0.sectionNumber != nil }
        let enclosing = sections.filter { $0.sectionNumber == parent && $0.first <= page && page <= $0.last }
        guard sections.isEmpty || enclosing.count == 1 else { return [] }
        let matches = text.split(whereSeparator: \.isNewline).filter { line in
            guard line.count < 130, let match = line.firstMatch(of: #/^\s*(\d+(?:\.\d+)*)\.?\s+\p{Lu}/#) else { return false }
            return match.1 == section
        }
        guard matches.count == 1, let heading = matches.first else { return [] }
        return [item.reference(page: page, unit: enclosing.first?.id, quote: String(heading))]
    }

    private mutating func bindStatements(in text: String) {
        let mentions = NamedStatement.mentions(text)
        guard !mentions.isEmpty else { return }
        var seen = Set<Reference>()
        for entry in entries {
            let item = entry.item
            if let note = item.record.content.note {
                for block in note.blocks where block.role != .code && (entry.ref.block == nil || entry.ref.block == block.id) {
                    let ref = item.reference(block: block.id)
                    guard seen.insert(ref).inserted else { continue }
                    let statements = NamedStatement.find(in: block.text)
                    for statement in statements {
                        guard let key = NamedStatement.key(statement.name), let names = mentions[key],
                              statements.lazy.filter({ NamedStatement.key($0.name) == key }).count == 1 else { continue }
                        let target = item.reference(block: block.id, quote: statement.name)
                        for name in names.sorted() { record(name, label: item.caption(for: target), targets: [target]) }
                    }
                }
                continue
            }
            guard let source = item.record.content.source, let page = entry.ref.page else { continue }
            let ref = item.reference(page: page)
            guard seen.insert(ref).inserted, let passage = readings[ref] else { continue }
            let headings = NamedStatement.find(in: passage)
            for statement in headings {
                guard let key = NamedStatement.key(statement.name), let names = mentions[key],
                      headings.lazy.filter({ $0.heading == statement.heading }).count == 1 else { continue }
                let explicit = source.units.filter { unit in
                    unit.first <= page && page <= unit.last && NamedStatement.key(unit.title) == key
                }
                let unit = explicit.count == 1 ? explicit.first : source.uniqueUnit(on: page)
                let target = item.reference(page: page, unit: unit?.id, quote: statement.heading)
                for name in names.sorted() { record(name, label: item.caption(for: target), targets: [target]) }
            }
        }
    }

    private mutating func record(_ text: String, label: String, targets: [Reference]) {
        let i: Int
        if let index = results.firstIndex(where: { $0.text == text }) {
            i = index
        } else {
            guard results.count < 64 else { return }
            i = results.count
            results.append(InlineLink(text: text, label: label, targets: []))
        }
        for ref in targets where !results[i].targets.contains(ref) {
            if results[i].targets.count < 12 { results[i].targets.append(ref) }
        }
    }
}

extension Saved {
    fileprivate func preciseTarget(_ ref: Reference) -> Reference {
        if let note = record.content.note, ref.block == nil, note.blocks.count == 1 {
            return reference(block: note.blocks[0].id)
        }
        if let project = record.content.project, ref.line == nil {
            if project.language == .lean {
                let targets = declarationTargets.filter { ref.file == nil || $0.file == ref.file }
                if targets.count == 1 { return targets[0] }
            }
            if ref.file == nil { return reference(file: project.root) }
        }
        return ref
    }

    func pageTargets(number: Int?, physical: Bool, section: String?) -> [Reference] {
        guard let source = record.content.source, source.readingPages > 0 else { return [] }
        let positions: [Int]
        if let number {
            if physical { positions = (1...source.readingPages).contains(number) ? [number] : [] }
            else { positions = source.positions(printed: String(number)) }
        } else { positions = [] }
        if let section {
            return source.units.compactMap { unit in
                guard unit.sectionNumber == section else { return nil }
                let pages = number == nil ? [unit.first] : positions.filter { unit.first <= $0 && $0 <= unit.last }
                guard pages.count == 1 else { return nil }
                return reference(page: pages[0], unit: unit.id)
            }
        }
        return positions.map { reference(page: $0, unit: source.uniqueUnit(on: $0)?.id) }
    }
}

extension Source {
    func positions(printed label: String) -> [Int] {
        guard pages > 0 else { return [] }
        if let printedPages {
            return printedPages.compactMap { $0.value == label ? Int($0.key) : nil }
                .filter { $0 > 0 && $0 <= pages }.sorted()
        }
        guard let number = Int(label), (1...pages).contains(number) else { return [] }
        return [number]
    }
}
