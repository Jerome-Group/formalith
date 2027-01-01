import Foundation
import PDFKit

struct PDFStructure {
    let pages: [[String]]
    let labels: [String: String]?

    init(_ document: PDFDocument) {
        var pages: [[String]] = []
        var labels: [String: String] = [:]
        for index in 0..<min(document.pageCount, 240) {
            let page = document.page(at: index)
            let body = (page?.string?.pdfReadingText ?? "").prefix(48_000).split(whereSeparator: \.isNewline).compactMap { String($0).nonempty }
            pages.append(body)
            if let label = page?.label?.nonempty, label != String(index + 1) { labels[String(index + 1)] = label }
        }
        self.init(pages: pages, labels: labels)
    }

    init(pages lines: [[String]], labels: [String: String] = [:]) {
        var labels = labels
        var offsets: [Int: Set<Int>] = [:]
        for (index, body) in lines.enumerated() {
            let number = index + 1
            for line in [body.first, body.last].compactMap({ $0 }) {
                let words = line.split(whereSeparator: \.isWhitespace)
                guard words.count == 1 || (line == line.uppercased() && line.count < 140) else { continue }
                for word in [words.first, words.last].compactMap({ $0 }) {
                    guard let printed = Int(word), (1...100_000).contains(printed), printed != number else { continue }
                    offsets[printed - number, default: []].insert(number)
                }
            }
        }
        let matches = offsets.filter { $0.value.count >= 3 && $0.value.count * 3 >= lines.count * 2 }
        if matches.count == 1, let (offset, hits) = matches.first {
            for page in hits where labels[String(page)] == nil { labels[String(page)] = String(page + offset) }
        }
        self.pages = lines
        self.labels = labels.isEmpty ? nil : labels
    }

    var openingTitle: String? {
        guard let opening = pages.first, let first = opening.first, first.count > 6 else { return nil }
        let heading = opening.prefix(3).prefix { $0 == $0.uppercased() && $0.contains(where: \.isLetter) }
        if !heading.isEmpty { return heading.joined(separator: " ").clipped(200) }
        guard first.count < 130, !first.hasSuffix("."), !first.hasPrefix("http") else { return nil }
        return first
    }

    func units(outline: [SourceUnit], count: Int) -> [SourceUnit] {
        if !outline.isEmpty {
            var result = outline
            for index in result.indices {
                let unit = result[index]
                guard unit.first > 0, unit.first <= pages.count else { continue }
                let lines = pages[unit.first - 1]
                let title = unit.title.components(separatedBy: " › ").last ?? unit.title
                let prefix = title.lowercased().prefix(22)
                guard let start = lines.lastIndex(where: { $0.lowercased().hasPrefix(prefix) }) else { continue }
                result[index].heading = lines[start]
                guard index > 0 else { continue }
                for previous in (0..<index).reversed() {
                    let prior = outline[previous]
                    guard prior.last >= unit.first - 1 else { break }
                    let shared = prior.first == unit.first || (prior.last == unit.first - 1 && start > 1)
                    guard shared, prior.last <= unit.first, result[previous].until == nil,
                          !unit.title.hasPrefix(prior.title + " › ") else { continue }
                    result[previous].last = unit.first
                    result[previous].until = lines[start]
                }
            }
            return result
        }
        guard count == pages.count else { return [] }
        var found: [SourceUnit] = []
        var previous: [Int] = []
        for (offset, body) in pages.enumerated() {
            for (i, line) in body.enumerated() {
                guard line.count <= 115, line != line.uppercased(), !line.hasSuffix(","),
                      let match = line.wholeMatch(of: #/(\d{1,3}(?:\.\d{1,3})*)\.?\s+\p{Lu}.+/#) else { continue }
                let number = match.1.split(separator: ".").compactMap { Int($0) }
                guard previous.lexicographicallyPrecedes(number) else { continue }
                if line.hasSuffix(".") {
                    guard previous.dropLast() == number.dropLast(),
                          number.last == (previous.last ?? 0) + 1 else { continue }
                }
                previous = number
                let page = offset + 1
                if let prior = found.indices.last {
                    let shared = i > 1 || found[prior].first == page
                    found[prior].last = shared ? page : page - 1
                    if shared { found[prior].until = line }
                }
                var title = line
                if i + 1 < body.count, body[i + 1].count < 30, body[i + 1].allSatisfy({ $0.isLowercase || $0 == " " }) {
                    title += " " + body[i + 1]
                }
                found.append(SourceUnit(title: title, first: page, last: count, heading: line))
                if found.count > 400 { return [] }
            }
        }
        return found.count >= 2 ? found : []
    }
}
