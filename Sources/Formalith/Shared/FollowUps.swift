import CryptoKit
import Foundation

extension String {
    var asksForHint: Bool {
        lowercased().contains(#/\b(?:(?:just|only|give me) (?:a |one |the first |a single )?(?:small |short |tiny )?hint|hint only|no (?:spoilers?|(?:final )?(?:solution|answer))|without (?:giving |revealing |showing )?(?:the )?(?:final )?(?:solution|answer))\b/#)
    }
}

/// A long conversation can display the same reply in the reader, history and composer.
private final class AnswerClues: Sendable {
    private final class Cache: @unchecked Sendable {
        let entries = NSCache<NSData, AnswerClues>()
        init() { entries.countLimit = 256 }
    }
    private static let cache = Cache()
    let headings: [String]
    let method: String?
    let topic: String?
    let equality: String?
    let matrix: Bool
    let blank: Bool

    static func read(_ answer: String) -> AnswerClues {
        let excerpt = String(answer.prefix(8_000))
        let key = Data(SHA256.hash(data: Data(excerpt.utf8))) as NSData
        if let value = cache.entries.object(forKey: key) { return value }
        let value = AnswerClues(excerpt)
        cache.entries.setObject(value, forKey: key)
        return value
    }

    private init(_ excerpt: String) {
        let sample = excerpt
            .replacing(#/(?ms)^[ \t]*(?:~~~|```).*?(?:^[ \t]*(?:~~~|```)|\z)/#, with: "")
            .replacing(#/`[^`\n]*`/#, with: "")
        headings = DiscussionEntry.headings(sample).compactMap(Self.topicLabel)
        let phrases = sample.matches(of: #/\*\*([^*\n]{4,86})\*\*/#).prefix(24).compactMap { Self.topicLabel(String($0.1)) }
        method = (phrases + headings).first { $0.contains(#/(?i)\b(?:theorem|identity|rule|criterion|method|law|formula|lemma|principle|algorithm|inequality|substitution|test|multipliers?|coordinates|projections?|parametrization|factorization|integration by parts)$/#) }
        topic = method ?? headings.first ?? phrases.first
        matrix = sample.localizedCaseInsensitiveContains("matrix")
        blank = sample.count < 600 && sample.contains(#/(?i)\bblank (?:pages?|showing[- ]work)\b/#)
            && sample.contains(#/(?i)\b(?:neither contains|no printed|no (?:mathematical )?(?:work|question|continuation))\b/#)
        equality = Self.workedEquality(in: sample)
    }

    private static let generic: Set<String> = [
        "approach", "case", "check", "claim", "conclusion", "definition", "definitions", "error", "example",
        "explanation", "method", "note", "part", "problem", "proof", "question", "result", "setup", "solution",
        "step", "summary", "takeaway", "theorem", "total", "verdict", "stopping point", "choice of method",
        "understanding the problem", "understanding the function", "exercises", "examples", "solutions",
        "every", "same", "here", "only", "then", "when", "since", "that", "both", "must"
    ]

    private static func topicLabel(_ raw: String) -> String? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: ".:")))
            .replacing(#/(?i)^(?:step|case|part) [\divx]+\s*[:.)—–-]\s*/#, with: "")
            .replacing(#/^(?:\d+(?:\.\d+)*[.)]?|\d*(?:\([a-z\d]+\))+)[.:]?\s*[-—–·]?\s+/#, with: "")
        guard (4...60).contains(text.count), text.split(separator: " ").count <= 9,
              text.contains(where: \.isLetter), !text.contains(where: { "$[]\\{}#|`*_<>".contains($0) }),
              !text.contains(#/(?i)^(?:[a-z]|[ivx]+|\d+)?(?:\([a-z\d]+\))*[.)]?$|(?:examiner|grader|book p\.|marks?\b|printed p\.)|\?$/#),
              !text.contains(#/(?i)^(?:[,:;=]|(?:yes|no|why|how|what|which|show|compute|check|use|prove|consider|find|choose|take|let|we|it|so|but|and|if|diagnose|recall|attempt)\b)/#) else { return nil }
        let stem = text.lowercased()
            .replacing(#/^(?:(?:a|the|an|each|first|next|last|independent|quick|numerical|final|alternative|another|direct|issued|official|original|prior|worked|earlier|short|correct|geometric|main|key|simple|important|special|your|our) )+/#, with: "")
            .replacing(#/\s+[\divx]+(?:\([a-z]\))?$/#, with: "")
        return generic.contains(stem) ? nil : text
    }

    private static func workedEquality(in excerpt: String) -> String? {
        let math = excerpt.matches(of: #/\$\$\s*([^\n$]{3,72})\s*\$\$|\$([^\n$]{3,72})\$|\\\((.{3,72}?)\\\)|\\\[\s*([^\n]{3,72}?)\s*\\\]/#)
        var best: String?
        for match in math {
            let expression = match.1 ?? match.2 ?? match.3 ?? match.4 ?? ""
            let value = String(expression).trimmed.replacing(#/[,.;:]$/#, with: "")
            guard value.contains("="), value.count > (best?.count ?? 0),
                  !value.contains("$"), !value.contains(#/\\[()\[\]]/#),
                  !value.contains(#/[&#%]|\\\\|\\(?:text|begin|end|href|url)|\[\[/#) else { continue }
            let label = MathLabel.plain(value)
            guard label.count <= 50, !label.contains(where: { "\\{}$_^".contains($0) }) else { continue }
            best = value
        }
        return best.map { "$\($0)$" }
    }
}

extension Turn {
    private var questionTopic: String? {
        let prefix = #/^(?i)(?:(?:why|when|how) (?:do|can|should) (?:we|I) (?:use|need|apply|prove|calculate|define)|what (?:is|are)|(?:can you )?(?:explain|show me|teach me about)) (.{3,56}?)(?: here| in this (?:proof|step))?[?.!]*$/#
        guard let match = question.trimmed.wholeMatch(of: prefix) else { return nil }
        let phrase = String(match.1).trimmed
        guard !phrase.contains(where: { "$[]{}\\?*".contains($0) }),
              !["it", "that", "this", "this step", "this proof", "the above", "these pages", "this problem", "the problem", "these steps", "this page", "the solution", "this question"].contains(phrase.lowercased()) else { return nil }
        return phrase
    }

    var isHint: Bool {
        mode == .hint || question.asksForHint
    }

    var nextQuestions: ReplySuggestions? {
        guard status == .finished, !answer.trimmed.isEmpty else { return nil }
        if !isHint, !ArithmeticReview.find(in: answer).isEmpty {
            return ReplySuggestions(directions: [
                "Recompute the flagged line and trace how it changes the result.",
                "Check the setup from the original question. Was anything omitted before that line?",
                "Can you verify the result using a different method?"
            ], draft: "Rework this from the original question. Check the setup, explain the flagged arithmetic and correct any later steps that depend on it.", title: nil)
        }
        if !isHint, let suggestions, suggestions.valid { return suggestions }
        if !isHint, let result = afterAction { return result }
        let named = inlineLinks?.first { link in
            guard link.resolved != nil, link.text.count <= 48, let key = NamedStatement.key(link.text) else { return false }
            return key.contains(#/^(?:theorem|lemma|proposition|definition|corollary) /#)
        }?.text
        let clues = AnswerClues.read(answer)
        let headings = clues.headings
        let method = clues.method ?? question.prefix(600).firstMatch(of:
            #/(?i)\b(?:chain rule|product rule|change of variables|integration by parts|partial fractions|proof by induction|proof by contradiction)\b/#).map { String($0.0) }
        let location = passage?.page.map { page in
            ReadingRange(images: [passage].compactMap { $0 } + (companions ?? []))?.label ?? "PDF page \(page)"
        }
        let problem = problemNumber.map { "problem \($0)" }
        let subject = method ?? clues.topic
        let topic = named ?? questionTopic ?? subject.map { "“\($0)”" } ?? problem ?? location ?? "this argument"
        let equality = clues.equality
        if isHint {
            if let equality {
                return ReplySuggestions(directions: [
                    "What tells me to use \(equality) here? Give me just the clue.",
                    "Which assumption should I check before using this equality?",
                    "Give me a simpler case where I can try the same step on my own."
                ], draft: "Starting from \(equality), give me one more hint without revealing the answer.", title: nil)
            }
            return ReplySuggestions(directions: [
                "Which definition should I recall for \(topic)? Leave the calculation to me.",
                "Give me a smaller case of \(topic) to try, without solving it.",
                "What should I check in my attempt before asking for the next hint?"
            ], draft: "Give me one more hint about \(topic), without revealing the answer.", title: nil)
        }
        if clues.blank, let location {
            return ReplySuggestions(directions: [
                "Is the blank space on \(location) intentional, or could a scan be missing?",
                "Find the nearest earlier question to \(location) in this chat and give me a hint.",
                "What working should I include if I attach my own solution for you to check?"
            ], draft: "Skip \(location). Find the next printed question in this reading and show its page before we continue.", title: nil)
        }
        let prompt = String(question.prefix(900))
        if let focus = problem ?? location, DiscussionHistory.comparesSolutions(prompt) ||
            prompt.contains(#/(?i)\b(?:examiner(?:['’]s)?|grader(?:['’]s)?|marking scheme|review annotations)\b/#) {
            let issue = subject == nil && named == nil ? "the argument on \(focus)" : topic
            return ReplySuggestions(directions: [
                "On \(focus), which step needs more than just a correct final answer?",
                "For \(issue), compare a convincing but incomplete justification with one that earns full credit.",
                "Give me two short attempts based on \(focus). Let me spot the flaw before you explain it."
            ], draft: "Go back to \(focus). Walk me through \(issue) line by line and show exactly what each line establishes.", title: nil)
        }
        if let problem {
            let check = equality.map { "How do we get \($0) in \(problem)? Show the intermediate steps." }
                ?? "Which detail in \(problem) tells me how to start?"
            let why = named ?? method
            return ReplySuggestions(directions: [
                check,
                why.map { "What lets me use “\($0)” in \(problem)? Check the conditions one by one." } ??
                    "How can I check the result of \(problem) using a different method?",
                "Change one assumption in \(problem). Let me decide whether the original approach still works."
            ], draft: "Take me back to the setup of \(problem). Explain why each condition matters, then let me choose the next step.", title: nil)
        }
        let apply = named.map { "Which hypothesis of \($0) does each part of this argument use?" } ??
            "Which assumption matters most for \(topic)? Show what fails without it."
        let practice = mode == .proof ? "Let me repair the gap in \(topic). What must my next line establish?" :
            "Give me a short exercise on \(topic). Keep the solution hidden."
        let example = clues.matrix ?
            "Work through \(topic) with a small matrix and show how each entry changes." :
            "Work through the smallest concrete example of \(topic) in the same notation."
        let bridge = headings.first.flatMap { first in
            headings.last.flatMap { last in first == last ? nil : "How does “\(first)” connect to “\(last)”? Use one example throughout." }
        }
        if let equality {
            let check = "How do we get \(equality)? Show the intermediate steps."
            let draft = named.map { "Show where \($0) enters the calculation. Write out the step just before it and the one just after it." }
                ?? "Show me the intermediate step leading to \(equality). Which definition justifies it?"
            return ReplySuggestions(directions: [check, named == nil ? bridge ?? apply : apply, practice], draft: draft, title: nil)
        }
        let next = bridge ?? "Can you explain why we need \(topic), starting from the definition?"
        return ReplySuggestions(directions: [apply, example, practice], draft: next, title: nil)
    }

    private var afterAction: ReplySuggestions? {
        if usage?.chore == "settings" {
            return ReplySuggestions(directions: [
                "Which settings apply across all of my workspaces?",
                "How do I change the model for just one chat?",
                "Which features use an extra model request?"
            ], draft: "Show my current reading and chat preferences.", title: nil)
        }
        if usage?.chore == "filing" {
            return ReplySuggestions(directions: [
                "Show me the updated subject hierarchy with the goals under each subfield.",
                "Which notes still have no goal or subject?",
                "Which tabs have similar names? Suggest clearer labels before changing anything."
            ], draft: "Show what’s filed here and which steps are still open.", title: nil)
        }
        guard let item = changes?.first, mode == .discuss || mode == .edit else { return nil }
        let title = StudyLabel.make(item.title, limit: 52)
        if item.kind == .manuscript {
            return ReplySuggestions(directions: [
                "Which claims in “\(title)” need stronger justification?",
                "Check the manuscript’s references against the source passages.",
                "Read the introduction as a first-time learner. Where does it skip a step?"
            ], draft: "Walk me through “\(title)” in the author’s order.", title: nil)
        }
        if item.kind == .note {
            return ReplySuggestions(directions: [
                "Which definitions does “\(title)” assume?",
                "Compare the saved statements with their sources. Flag differences.",
                "Give me one problem that uses “\(title)”. Keep the solution hidden."
            ], draft: "Explain the key step in “\(title)” with a concrete example.", title: nil)
        }
        return nil
    }
}
