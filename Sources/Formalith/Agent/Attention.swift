import Foundation

struct ContextAttention {
    let terms: Set<String>
    let reading: Reference?

    init(question: String, reading: Reference?) {
        let words = Self.words(question).filter { !Self.common.contains($0) }
        terms = Set(words.prefix(24))
        self.reading = reading
    }

    struct Match {
        var score = 0
        var matched = false
        var strong = false
        var linked = false
        var reasons: [String] = []
        var block: UUID?
        var unit: UUID?
    }

    func match(_ item: Saved, in goal: UUID?) -> Match {
        let importance = item.record.priority(in: goal)
        var result = Match(score: importance * 10, reasons: ["Importance \(importance)/5"])
        let header = termsIn(item.title + " " + item.record.tags.joined(separator: " "))
        var matched = header
        var anchored = false
        switch item.record.content {
        case .note(let note):
            if let origin = note.originGoal, origin != goal {
                result.score -= 5
                result.reasons.append("Another goal’s notation")
            }
            let selected = reading.flatMap { $0.record == item.id ? $0.block : nil }
            var best = 0
            for block in note.blocks {
                if block.id == selected {
                    result.block = block.id
                    break
                }
                let linked = block.citations.contains(where: samePassage)
                let words = termsIn(block.text)
                let weight = words.count + (linked ? 4 : 0)
                if weight > best {
                    matched = header.union(words)
                    result.block = block.id
                    best = weight
                    anchored = linked
                }
            }
            anchored = anchored || note.sources.contains(where: samePassage)
        case .source(let book):
            if book.origin == .supplied { result.reasons.append("Imported source") }
            var best = 0
            for unit in book.units {
                let words = termsIn(unit.title)
                if words.count > best {
                    result.unit = unit.id
                    matched = header.union(words)
                    best = words.count
                }
            }
        case .annotation(let mark):
            anchored = samePassage(mark.passage)
            matched.formUnion(termsIn(mark.idea + " " + mark.question + " " + mark.answer))
        case .relation(let link):
            matched.formUnion(termsIn(link.reason))
        case .exercise(let work):
            if let source = work.source { anchored = samePassage(source) }
            matched.formUnion(termsIn(work.prompt))
        case .project(let project):
            if let ref = project.basis { anchored = samePassage(ref) }
            matched.formUnion(termsIn(project.proofTarget ?? ""))
        default: break
        }
        result.linked = anchored
        result.matched = anchored || !matched.isEmpty
        result.strong = anchored || !header.isEmpty || matched.count > 1
        if anchored {
            result.score += 30
            result.reasons.append("Same passage")
        }
        if !matched.isEmpty {
            result.score += 18 + min(20, 6 * matched.count)
            result.reasons.append("Question matches " + matched.sorted().prefix(4).joined(separator: ", "))
        }
        return result
    }

    private func samePassage(_ candidate: Reference) -> Bool {
        guard let reading, reading.record == candidate.record,
              reading.revision == candidate.revision || (reading.sourceDigest != nil && reading.sourceDigest == candidate.sourceDigest)
        else { return false }
        if let block = reading.block { return block == candidate.block }
        if let unit = reading.unit, let other = candidate.unit, unit != other { return false }
        if let page = reading.page { return page == candidate.page }
        if let unit = reading.unit { return unit == candidate.unit }
        if let file = reading.file { return file == candidate.file }
        return false
    }

    private func termsIn(_ text: String) -> Set<String> {
        guard !terms.isEmpty else { return [] }
        return terms.intersection(Self.words(text))
    }

    private static func words(_ text: String) -> [String] {
        let prefix: Substring = text.prefix(16_000)
        let words: [Substring] = prefix.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        var result: [String] = []
        var index = words.startIndex
        while index < words.endIndex {
            let word = words[index]
            index += 1
            if numbered.contains(word), index < words.endIndex, let n = Int(words[index]) {
                result.append("\(word) \(n)")
                index += 1
            } else if (3...50).contains(word.count) {
                result.append(String(word))
            }
        }
        return result
    }

    private static let numbered: Set<Substring> = ["lecture", "tutorial", "chapter", "week", "sheet"]

    private static let common = Set("the and but this that with for from are where which does what why how when used show explain could would please can you using help answer first step about point our have into not these give just there then here start understand need proof example each either before after short paragraph draft drafts current cite full exact reading second tell same words edits".split(separator: " ").map(String.init))
}
