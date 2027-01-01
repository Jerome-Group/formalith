import Foundation

extension String {
    var asksForHint: Bool {
        lowercased().contains(#/\b(?:(?:just|only|give me) (?:a |one |the first |a single )?(?:small |short |tiny )?hint|hint only|no (?:spoilers?|(?:final )?(?:solution|answer))|without (?:giving |revealing |showing )?(?:the )?(?:final )?(?:solution|answer))\b/#)
    }
}

extension Turn {
    private var questionTopic: String? {
        let prefix = #/^(?i)(?:(?:why|when|how) (?:do|can|should) (?:we|I) (?:use|need|apply|prove|calculate|define)|what (?:is|are)|(?:can you )?(?:explain|show me|teach me about)) (.{3,56}?)(?: here| in this (?:proof|step))?[?.!]*$/#
        guard let match = question.trimmed.wholeMatch(of: prefix) else { return nil }
        let phrase = String(match.1).trimmed
        guard !phrase.contains(where: { "$[]{}\\?*".contains($0) }),
              !["it", "that", "this", "this step", "this proof", "the above"].contains(phrase.lowercased()) else { return nil }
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
        let name = inlineLinks?.first { $0.resolved != nil && NamedStatement.key($0.text) != nil }?.text
        let headings = answer.matches(of: #/(?m)^#{1,4}\s+(?:\d+[.)]\s+)?([^\n]+)/#)
            .map { String($0.1).replacingOccurrences(of: "**", with: "").trimmed }
            .filter { (4...74).contains($0.count) && !$0.contains("[[") && !$0.contains("$") }
        let topic = name ?? headings.last.map { "“\($0)”" } ?? questionTopic ?? "this step"
        if isHint {
            if let equality = workedEquality {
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
        let example = answer.localizedCaseInsensitiveContains("matrix") || answer.contains("matrix}") ?
            "Work through \(topic) with a small matrix and show how each entry changes." :
            "Work through the smallest concrete example of \(topic) in the same notation."
        let apply = name.map { "Which hypothesis of \($0) does each part of this argument use?" } ??
            "Which assumption matters most for \(topic)? Show what fails without it."
        let practice = mode == .proof ? "Let me repair the gap in \(topic). What must my next line establish?" :
            "Give me a short exercise on \(topic). Keep the solution hidden."
        if let equality = workedEquality {
            let check = "Can you derive \(equality) one equality at a time?"
            let draft = name.map { "Show where \($0) enters the calculation. Write out the step just before it and the one just after it." }
                ?? "Show me the intermediate step leading to \(equality). Which definition justifies it?"
            return ReplySuggestions(directions: [check, apply, practice], draft: draft, title: nil)
        }
        let next = headings.first.flatMap { first in
            headings.last.flatMap { last in first == last ? nil : "How do we get from “\(first)” to “\(last)”? Show the missing inference." }
        } ?? "Can you explain why we need \(topic), starting from the definition?"
        return ReplySuggestions(directions: [apply, example, practice], draft: next, title: nil)
    }

    private var workedEquality: String? {
        let excerpt = String(answer.prefix(8_000))
            .replacing(#/(?ms)^[ \t]*(?:~~~|```).*?(?:^[ \t]*(?:~~~|```)|\z)/#, with: "")
            .replacing(#/`[^`\n]*`/#, with: "")
        let math = excerpt.matches(of: #/\$\$\s*([^\n$]{3,72})\s*\$\$|\$([^\n$]{3,72})\$|\\\((.{3,72}?)\\\)|\\\[\s*([^\n]{3,72}?)\s*\\\]/#)
        var best: String?
        for match in math {
            let expression = match.1 ?? match.2 ?? match.3 ?? match.4 ?? ""
            let value = String(expression).trimmed.replacing(#/[,.;:]$/#, with: "")
            guard value.contains("="), value.count > (best?.count ?? 0),
                  !value.contains("$"), !value.contains(#/\\[()\[\]]/#),
                  !value.contains(#/[&#%]|\\\\|\\(?:text|begin|end|href|url)|\[\[/#) else { continue }
            best = value
        }
        return best.map { "$\($0)$" }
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
