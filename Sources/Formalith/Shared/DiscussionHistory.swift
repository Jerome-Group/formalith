import Foundation

/// Choose earlier answers by their original position, before clipping or numbering citations.
struct DiscussionHistory {
    let focused: [Int]
    let recent: [Int]
    let matchedAllPageProblems: Bool

    private static func asksForWholePaper(_ text: String) -> Bool {
        text.contains(#/(?i)\b(?:(?:whole|entire|full|complete) (?:paper|document|exam|answer key|solutions?|worksheet)|all (?:the )?(?:questions|problems|pages))\b/#)
    }

    static func reviewsFeedback(_ question: String) -> Bool {
        !asksForWholePaper(question) && (comparesSolutions(question) ||
            question.contains(#/(?i)\b(?:examiner(?:['’]s)?|grader(?:['’]s)?|marking scheme|review annotations|written feedback)\b/#))
    }

    static func comparesSolutions(_ question: String) -> Bool {
        let text = question.lowercased()
        guard !asksForWholePaper(text) else { return false }
        return text.contains(#/\b(?:solutions?|answer key|mark(?:ing)? scheme)\b/#) &&
               text.contains(#/\b(?:earlier|previous|prior|our work|walkthroughs?|in this chat)\b/#) &&
               text.contains(#/\b(?:check|compare|comparing|verify|review|reconcile|against)\b/#)
    }

    init(_ turns: [Turn], question: String, source: UUID? = nil, problemsOnPages: Set<Int> = [],
         eligible: (Turn) -> Bool) {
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
        for match in prompt.matches(of: #/\b(?:reply|exchange)\s*#?(\d{1,5})\b(?!\.\d)/#) {
            guard found.count < 6, let n = Int(match.1), turns.indices.contains(n - 1),
                  !found.contains(n - 1), eligible(turns[n - 1]) else { continue }
            found.append(n - 1)
        }
        if prompt.contains(#/\bfirst (?:question|reply|answer|exchange|message|example)\b/#),
           let first = turns.firstIndex(where: { $0.status == .finished && !$0.answer.isEmpty }), eligible(turns[first]) {
            if found.count < 6 && !found.contains(first) { found.append(first) }
            pages.removeAll()
        }
        let compare = Self.comparesSolutions(question)
        let fromPages = compare && problems.isEmpty && pages.isEmpty && found.isEmpty && !problemsOnPages.isEmpty
        if fromPages { problems = problemsOnPages }
        for i in turns.indices.reversed() {
            if (pages.isEmpty && problems.isEmpty) || found.count == 6 { break }
            let turn = turns[i]
            guard eligible(turn) else { continue }
            var matched = false
            if !problems.isEmpty, let n = turn.problemNumber,
               !(compare && Self.comparesSolutions(turn.question)), problems.remove(n) != nil { matched = true }
            if !pages.isEmpty {
                for ref in [turn.passage].compactMap({ $0 }) + (turn.companions ?? []) {
                    guard source == nil || ref.record == source else { continue }
                    if let n = ref.page, pages.remove(n) != nil { matched = true }
                }
            }
            if matched && !found.contains(i) { found.append(i) }
        }
        focused = found
        let others = turns.indices.suffix(12).reversed().filter { !found.contains($0) && eligible(turns[$0]) }
        matchedAllPageProblems = fromPages && problems.isEmpty
        recent = matchedAllPageProblems ? [] : others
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
    func replyLead(in turns: [Turn]) -> String {
        guard let position = turns.firstIndex(where: { $0.id == id }), position + 1 < turns.count else { return "" }
        return "About reply \(position + 1) in this chat, “\(question.clipped(120))”\n"
    }

    var problemNumber: Int? {
        let prompt = question.prefix(600).lowercased()
        guard let match = prompt.firstMatch(of: #/\b(?:problem|question|exercise|q)\s*#?\s*(\d{1,4})\b(?!\.\d)/#) else { return nil }
        return Int(match.1)
    }
}

/// Display only. Keep the original prompt, answer and reference keys intact.
struct DiscussionEntry: Identifiable, Equatable {
    let id: UUID
    let number: Int
    let title: String
    let caption: String
    private let question: String
    private let answer: String
    private let pages: [Int]
    private let problem: Int?

    init(_ turn: Turn, at index: Int) {
        id = turn.id
        number = index + 1
        question = turn.question
        answer = turn.status == .finished ? turn.answer : ""
        problem = turn.problemNumber
        let refs = [turn.passage].compactMap { $0 } + (turn.companions ?? [])
        pages = refs.flatMap { [$0.page, $0.printedPage.flatMap(Int.init)].compactMap { $0 } }
        var labels = [String]()
        if let problem { labels.append("Q\(problem)") }
        if let range = ReadingRange(images: refs), range.pages.count > 1 {
            labels.append("pp. \(range.pages.lowerBound)–\(range.pages.upperBound)")
        } else if let locator = turn.passage?.locator.nonempty {
            labels.append(locator)
        }
        if let name = turn.passage?.sourceTitle?.nonempty {
            labels.append(StudyLabel.make(name, limit: 48))
        }
        if turn.status != .finished { labels.insert(turn.isSavedQuestion ? "Saved question" : turn.status.rawValue.capitalized, at: 0) }
        caption = labels.joined(separator: " · ")
        let topic = Self.headings(answer).first
        let fallback = String(turn.question.prefix(500)).nonempty ?? turn.mode.rawValue
        title = MathLabel.plain(topic ?? turn.suggestions?.title?.nonempty ?? fallback).clipped(140)
    }

    static func headings(_ answer: String) -> [String] {
        var topics = [String]()
        let text = String(answer.prefix(8_000))
        for m in text.matches(of: #/(?m)^#{1,5}[ \t]+([^\n]+)/#).prefix(14) {
            let line = String(m.1)
                .replacing(#/\[\[[RHT]\d+(?::[psb]\d+(?:\.\d+)*)*\]\]/#, with: "")
                .replacing(#/(?i)^(?:(?:lecture|pdf)\s+)?(?:pages?|pp?\.|slides?|questions?|problems?)\s*\d+(?![.\d]\d)(?:\s*[-–]\s*\d+)?\s*(?:\(printed [^)]+\))?\s*[-:—–·]?\s*/#, with: "")
                .replacingOccurrences(of: "**", with: "")
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "#")))
            guard line.count >= 4,
                  !line.contains(#/(?i)^(?:part\s+)?\(?(?:[a-z]|\d+|[ivx]+)(?:\.[a-z]|\([a-z\d]+\))*\)?[.:]?$|^(?:solution|proof|answer|overview|connection and scope|step \d+|worked example|setup|example \d+|given|the idea|approach)$/#) else { continue }
            guard !line.contains(#/^(?i)(?:\d+(?:\.\d+)*[.)]?\s*)?(?:final answers?|summary|main lessons|conclusion|recap|key takeaways?|why (?:this|it) matters|what to remember|(?:\w+ )?(?:principles|things) to remember|independent check|solution check|verdict|examiner[’']s feedback|a worked example|what comes next)\b/#),
                  !line.contains(#/^(?i)(?:part [ivx\d]+|(?:lecture|tutorial|midterm|final|question|problem)\s*#?\d+)[\s—–:·-]*(?:\[[^\]]+\])?$/#) else { continue }
            topics.append(line)
        }
        return topics
    }

    func matches(_ query: String) -> Bool {
        if query.isEmpty { return true }
        if let page = query.firstMatch(of: #/^(?i)(?:pp?\.|pages?|pdf)\s*(\d+)$/#), let n = Int(page.1) {
            return pages.contains(n)
        }
        if let question = query.firstMatch(of: #/^(?i)(?:q|question|problem)\s*#?(\d+)$/#) {
            return problem == Int(question.1)
        }
        if let n = Int(query) {
            return n == number || n == problem || pages.contains(n)
        }
        return [title, caption, question, answer].contains { $0.localizedStandardContains(query) }
    }
}
