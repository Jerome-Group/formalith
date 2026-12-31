import Foundation

/// Checks the fragments accepted by create_project. Existing projects keep their own preambles and macros.
struct PaperDraft {
    private var labels: Set<String> = []
    private var links: Set<String> = []

    static func validate(abstract: String, body: String) throws {
        var draft = PaperDraft()
        try draft.check(abstract, in: "abstract")
        try draft.check(body, in: "body")
        if let missing = draft.links.subtracting(draft.labels).sorted().first {
            throw Problem.message("No paper saved. Supply a matching \\label{\(missing)} or correct the reference.")
        }
    }

    private mutating func check(_ text: String, in part: String) throws {
        func invalid(_ detail: String) -> Problem {
            .message("No paper saved. Check the \(part). \(detail)")
        }
        var expected: [String] = []
        let tokens = #/%[^\r\n]*|\\(begin|end)\s*\{([a-zA-Z*]+)\}|\\(label|(?:eq|page|auto)?ref\*?|namedref\s*\{[^{}\n]*\})\s*\{([^{}\n]*)\}|\\[a-zA-Z]+|\\[^\n]|\$\$?|[{}]|\^\^/#
        for token in text.matches(of: tokens) {
            let value = String(token.0)
            if value.hasPrefix("%") { continue }
            if let action = token.3, let label = token.4 {
                guard let key = String(label).nonempty else { throw invalid("Specify a nonempty reference name.") }
                if action == "label" {
                    guard labels.insert(key).inserted else { throw invalid("Duplicate label \(key.clipped(60)).") }
                } else {
                    links.insert(key)
                }
                continue
            }
            if token.1 == "begin", let name = token.2 {
                expected.append("\\end{\(name)}")
                continue
            }
            let closing: String
            switch value {
            case "{": expected.append("}"); continue
            case #"\("#: expected.append(#"\)"#); continue
            case #"\["#: expected.append(#"\]"#); continue
            case "$", "$$":
                if expected.last != value { expected.append(value); continue }
                closing = value
            case "}", #"\)"#, #"\]"#: closing = value
            case "^^", #"\input"#, #"\include"#, #"\catcode"#, #"\write"#, #"\openout"#, #"\newcommand"#, #"\renewcommand"#, #"\def"#:
                throw invalid("Use only the built-in manuscript commands.")
            default:
                guard token.1 == "end", let name = token.2 else { continue }
                closing = "\\end{\(name)}"
            }
            guard let next = expected.popLast() else { throw invalid("Unexpected \(closing).") }
            guard closing == next else { throw invalid("Expected \(next) before \(closing).") }
        }
        if let next = expected.last { throw invalid("Missing \(next).") }
    }
}
