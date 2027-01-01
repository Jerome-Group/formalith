import Foundation

/// Choose earlier answers by their original position, before clipping or numbering citations.
struct DiscussionHistory {
    let focused: [Int]
    let recent: [Int]

    init(_ turns: [Turn], question: String, source: UUID? = nil, eligible: (Turn) -> Bool) {
        let prompt = question.lowercased()
        var problems = Set<Int>()
        var pages = Set<Int>()
        for match in prompt.matches(of: #/\b(problems?|questions?|exercises?|q|pages?|pp?\.|slides?)\s*#?\s*(\d{1,4}(?:(?:\s*(?:,|–|-|to|and|&)\s*(?:and\s+)?(?:q\s*)?)\d{1,4})*)\b(?!\.\d)/#) {
            let numbers = Self.numbers(match.2)
            if match.1.hasPrefix("page") || match.1.hasPrefix("slide") || match.1.hasSuffix(".") {
                pages.formUnion(numbers)
            } else {
                problems.formUnion(numbers)
            }
        }

        var found = [Int]()
        if prompt.contains(#/\bfirst (?:question|reply|answer|exchange|message|example)\b/#),
           let first = turns.firstIndex(where: { $0.status == .finished && !$0.answer.isEmpty }), eligible(turns[first]) {
            found.append(first)
            pages.removeAll()
        }
        for i in turns.indices.reversed() {
            if (pages.isEmpty && problems.isEmpty) || found.count == 6 { break }
            let turn = turns[i]
            guard eligible(turn) else { continue }
            var matched = false
            if !problems.isEmpty, let n = turn.problemNumber, problems.remove(n) != nil { matched = true }
            if !pages.isEmpty {
                for ref in [turn.passage].compactMap({ $0 }) + (turn.companions ?? []) {
                    guard source == nil || ref.record == source else { continue }
                    if let n = ref.page, pages.remove(n) != nil { matched = true }
                }
            }
            if matched && !found.contains(i) { found.append(i) }
        }
        focused = found
        recent = turns.indices.suffix(12).reversed().filter { !found.contains($0) && eligible(turns[$0]) }
    }

    private static func numbers(_ phrase: Substring) -> Set<Int> {
        var result = Set<Int>()
        for group in phrase.matches(of: #/(\d{1,4})(?:\s*(?:–|-|to)\s*(\d{1,4}))?/#) {
            guard let n = Int(group.1), n > 0 else { continue }
            let last = group.2.flatMap { Int($0) } ?? n
            guard n <= last, last - n < 12 else { continue }
            result.formUnion(n...last)
        }
        return result
    }

    /// A worked answer often puts both the result and its check in the last paragraph.
    static func excerpt(_ text: String, bytes: Int) -> String {
        guard text.utf8.count > bytes else { return text }
        let gap = "\n[… middle omitted …]\n"
        let room = bytes - gap.utf8.count
        guard room > 0 else { return "" }
        let left = text.utf8.prefix(room / 2)
        let right = text.utf8.suffix(room - room / 2)
        var start = left.endIndex
        while start.samePosition(in: text) == nil { start = text.utf8.index(before: start) }
        var end = right.startIndex
        while end.samePosition(in: text) == nil { end = text.utf8.index(after: end) }
        return text[..<start] + gap + text[end...]
    }
}

extension Turn {
    var problemNumber: Int? {
        let prompt = question.prefix(600).lowercased()
        guard let match = prompt.firstMatch(of: #/\b(?:problem|question|exercise|q)\s*#?\s*(\d{1,4})\b(?!\.\d)/#) else { return nil }
        return Int(match.1)
    }
}
