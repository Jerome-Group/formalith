import Foundation

struct ReadingCopy {
    enum Format { case markdown, handout }
    struct Credit {
        let target: Reference?
        let label: String

        var page: (edition: Reference, title: String, location: String)? {
            guard let target, target.page != nil, let split = label.range(of: " · p. ") else { return nil }
            return (Reference(record: target.record, revision: target.revision),
                    String(label[..<split.lowerBound]), String(label[split.upperBound...]))
        }
    }

    let state: LibraryState
    let format: Format
    private(set) var sources = [Credit]()
    private var numbers = [Reference: Int]()
    private var printed = Set<Reference>()

    init(in state: LibraryState, format: Format = .markdown) {
        self.format = format
        self.state = state
    }

    mutating func note(_ value: Note) -> String {
        let body = value.blocks.map { block in
            var rendered = block
            printed.removeAll(keepingCapacity: true)
            rendered.text = text(block)
            if block.hasPrintedRole { rendered.role = .paragraph }
            var result = rendered.markdown
            let notes = block.citations.compactMap { ref -> String? in
                guard !printed.contains(ref) else { return nil }
                return marker(citation(ref))
            }
            if !notes.isEmpty {
                result += (block.role == .code || block.role == .equation ? "\n\n" : " ") + notes.joined()
            }
            return result
        }.joined(separator: "\n\n")
        return body + endnotes
    }

    mutating func include(_ references: [Reference]) {
        for ref in references where numbers[ref] == nil {
            if state.current[ref.record]?.kind == .conversation { continue }
            _ = register(citation(ref))
        }
    }

    mutating func passageNumber(_ ref: Reference) -> Int {
        register(citation(ref))
    }

    private func citation(_ ref: Reference) -> InlineLink {
        let label = state.current[ref.record].flatMap { $0.revision == ref.revision ? $0.caption(for: ref) : nil }
        let fallback = [ref.sourceTitle ?? "Source", ref.locator.nonempty].compactMap { $0 }.joined(separator: " · ")
        return InlineLink(text: "", label: label ?? fallback, targets: [ref])
    }

    mutating func chat(_ turns: [Turn]) -> String {
        let body = turns.map { turn in
            let response = answer(turn)
            let status = turn.status == .finished ? "" : "\n\n_\(turn.status.rawValue)_"
            return "**Question.** \(turn.question)\n\n\(response)\(status)"
        }.joined(separator: "\n\n---\n\n")
        return body + endnotes
    }

    mutating func answer(_ turn: Turn) -> String {
        resolve(turn.reviewedAnswer, links: turn.inlineLinks ?? [])
    }

    mutating func text(_ block: Block) -> String {
        guard block.role != .code, block.role != .equation else { return block.text }
        return resolve(block.text, links: block.inlineLinks ?? [])
    }

    var endnotes: String {
        guard !sources.isEmpty else { return "" }
        let counts = sources.reduce(into: [Reference: Int]()) { counts, source in
            if let page = source.page { counts[page.edition, default: 0] += 1 }
        }
        var names = [Reference: String]()
        let lines = sources.enumerated().map { index, source in
            let mark = "[^\(index + 1)]: "
            guard let page = source.page, counts[page.edition, default: 0] > 1 else { return mark + source.label }
            if let name = names[page.edition] { return mark + name + " · p. " + page.location }
            let name = "Source \(names.count + 1)"
            names[page.edition] = name
            return mark + name + " · " + source.label
        }
        return "\n\n" + lines.joined(separator: "\n")
    }

    private mutating func resolve(_ text: String, links: [InlineLink]) -> String {
        let keys = links.filter { $0.text.hasPrefix("[[") }
        guard !keys.isEmpty else { return text }
        var result = ""
        var cursor = text.startIndex
        for match in text.matches(of: #/`+[^`]*`+|~~~[\s\S]*?~~~|\[\[[^\n\]]{1,160}\]\]/#) {
            guard let link = keys.first(where: { $0.text == match.0 }) else { continue }
            var prefix = String(text[cursor..<match.range.lowerBound])
            if let ref = link.resolved, let page = ref.printedPage ?? ref.page.map(String.init),
               link.status(in: state) == .current,
               link.displayLabel(in: state).components(separatedBy: " · ").contains("p. " + page),
               let printed = prefix.firstMatch(of: #/(?:,\s*|\s+on\s+)(?:printed\s+)?p\.\s*([\w-]+)(?:,\s*§([\d.]*\d))?([.,;:]?)\s*$/#),
               printed.1 == page, printed.2.map({ link.text.hasSuffix(":s" + $0 + "]]") }) ?? true {
                prefix.replaceSubrange(printed.range, with: String(printed.3) + " ")
            }
            result += prefix
            cursor = match.range.upperBound
            if format == .handout && result.last == " " {
                result.removeLast()
                result.append("\u{a0}")
            }
            result += marker(link)
        }
        return result + text[cursor...]
    }

    private mutating func marker(_ link: InlineLink) -> String {
        if let ref = link.resolved { printed.insert(ref) }
        let number = register(link)
        return format == .markdown ? "[^\(number)]" : "[[\(number)]](#reading-\(number))"
    }

    private mutating func register(_ link: InlineLink) -> Int {
        if let ref = link.resolved, let existing = numbers[ref] { return existing }
        let status = link.status(in: state)
        let name = link.displayLabel(in: state).split(whereSeparator: \.isNewline).joined(separator: " ")
        let label = status == .current ? name : name + " · " + status.rawValue
        sources.append(Credit(target: link.resolved, label: label))
        if let ref = link.resolved { numbers[ref] = sources.count }
        return sources.count
    }
}

extension Block {
    var hasPrintedRole: Bool {
        switch role {
        case .paragraph, .equation, .code, .heading: return false
        default:
            let lead = text.trimmed.drop(while: { $0 == "*" || $0 == "_" })
            return lead.hasPrefix(role.rawValue + ".") || lead.hasPrefix(role.rawValue + ":") ||
                (role == .proof && (lead.hasPrefix("Proof of ") || lead.hasPrefix("Proof that ")))
        }
    }
}
