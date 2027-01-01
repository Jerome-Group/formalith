import Foundation
import Providers

struct ComposerGuide: Hashable, Sendable {
    struct Target: Hashable, Sendable {
        let reference: Reference
        let title: String
        let role: String
    }

    enum Action: String, Codable, Sendable {
        case teach, hint, example, check, formalize, explore, clarify, resume

        var label: String {
            switch self {
            case .teach: "Teach me"
            case .hint: "One hint"
            case .example: "Example"
            case .check: "Check step"
            case .formalize: "Use Lean"
            case .explore: "Explore"
            case .clarify: "Clarify"
            case .resume: "Continue"
            }
        }

        var prompt: String {
            switch self {
            case .teach: "Start with the definitions and explain why each step is needed."
            case .hint: "Give just the first useful hint. Leave the solution to me."
            case .example: "Show me with numbers, using one example throughout."
            case .check: "Check my reasoning and point out the first missing justification."
            case .formalize: "Explain the claim and formalize its exact statement in Lean."
            case .explore: "Walk me through this result and its proof from first principles."
            case .clarify: "Which definition applies here, and how can I tell?"
            case .resume: "Pick up where we stopped. What should I try next?"
            }
        }
    }

    struct Step: Codable, Hashable, Sendable {
        var action: Action
        var target: Reference?
        var title: String?
    }

    struct Suggestion: Codable, Sendable {
        var suffix: String?
        var next: [Step]
        var origin = "Local"
        var reused = false
        var usage: UsageTotals?
    }

    let workspace: UUID
    let request: ContextRequest
    let mode: TutorMode
    let targets: [Target]
    let hint: Bool
    let combined: Bool
    let preferred: Action
    let emptyDraft: String?

    init(workspace: UUID, state: LibraryState, request: ContextRequest, mode: TutorMode) {
        self.workspace = workspace
        self.request = request
        self.mode = mode
        let chat = request.chat.flatMap { state.current[$0] }
        let turns = chat?.record.content.conversation?.turns
        let focus: Turn?
        if let selection = request.selection {
            if selection.record == chat?.id, selection.revision == chat?.revision, selection.quote.isEmpty,
               let block = selection.block {
                focus = turns?.first { $0.id == block }
            } else { focus = nil }
        } else { focus = turns?.last }
        if request.question.isEmpty, request.additional.isEmpty, let chat, let focus,
           !focus.intersects(request.excluded), !request.excludes(chat.id),
           mode != .hint || focus.mode == .hint {
            emptyDraft = focus.nextQuestions?.draft
        } else { emptyDraft = nil }
        let text = request.question.lowercased().replacingOccurrences(of: "’", with: "'")
        hint = mode == .hint || text.asksForHint || text.contains(#/\b(?:hints?|nudge|spoilers?|without (?:the )?(?:answer|solution|solving)|(?:don't|do not|no) (?:give|show|tell|answer|solve|reveal|solution|proof))\b/#)
        let lean = text.contains(#/\b(?:lean|formaliz\w*|formalis\w*)\b/#)
        let explain = text.contains(#/\b(?:teach|explain|why|understand|walk)\b/#)
        combined = lean && explain
        if hint { preferred = .hint }
        else if lean { preferred = .formalize }
        else if text.contains(#/\b(?:example|numbers?|matrices|concrete)\b/#) { preferred = .example }
        else if text.contains(#/\b(?:check|wrong|mistake|gap|correct)\b/#) { preferred = .check }
        else if text.contains(#/\b(?:explore|branch|own (?:chat|thread)|separate)\b/#) { preferred = .explore }
        else if explain { preferred = .teach }
        else if text.contains(#/\b(?:which|ambiguous|meaning|definition)\b/#) { preferred = .clarify }
        else if text.isEmpty, request.selection == nil, let id = request.chat,
                state.current[id]?.record.content.conversation?.turns.isEmpty == false { preferred = .resume }
        else {
            preferred = switch mode {
            case .example: .example
            case .proof: .check
            case .formalize: .formalize
            default: .teach
            }
        }
        targets = hint ? [] : Self.related(in: state, request: request)
    }

    private static func related(in state: LibraryState, request: ContextRequest) -> [Target] {
        let goal = request.goal
        let query = ContextAttention(question: request.question, reading: request.selection)
        var candidates: [(Int, Target)] = []
        for item in state.active {
            guard !request.excludes(item.id), state.conflicts[item.id] == nil, state.waiting[item.id] == nil,
                  !item.record.refers(to: request.excluded) else { continue }
            let explicit = request.selection?.record == item.id
            if explicit && request.selection?.revision != item.revision { continue }
            let attached = explicit || request.additional.contains(item.id)
            let local = (goal.map(item.record.goals.contains) == true || goal == item.id)
            guard attached || local || request.fullWorkspace else { continue }
            var match = query.match(item, in: goal)
            var ref = item.ref
            var role = item.kind.rawValue
            switch item.record.content {
            case .note(let note):
                guard !note.blocks.isEmpty, !note.collectsExchanges || attached else { continue }
                let block = note.blocks.first { $0.id == match.block } ?? note.blocks[0]
                ref = item.reference(block: block.id)
                role = block.role.rawValue
                if block.role == .theorem || block.role == .definition { match.score += 24 }
            case .exercise(let exercise):
                guard exercise.open || attached else { continue }
            case .goal, .project: break
            case .source(let source):
                if let unit = source.units.first(where: { $0.id == match.unit }) {
                    ref = item.reference(page: unit.first, unit: unit.id)
                }
            case .conversation(let chat):
                guard request.fullWorkspace || attached, item.id != request.chat,
                      let turn = chat.turns.last(where: { $0.status == .finished && !$0.intersects(request.excluded) }) else { continue }
                ref = item.reference(block: turn.id)
                let hit = query.terms.intersection(ContextAttention(question: turn.question, reading: nil).terms).count
                if hit > 0 { match.score += 23 + hit * 5; match.strong = true }
            default: continue
            }
            guard attached || local || match.strong else { continue }
            if explicit, let selected = request.selection {
                ref = selected
            }
            if !explicit { ref.quote = "" }
            let priority = (explicit ? 900 : attached ? 800 : local ? 50 : 0) + match.score
            candidates.append((priority, Target(reference: ref, title: item.title.clipped(90),
                                                role: role)))
        }
        return candidates.sorted {
            $0.0 == $1.0 ? $0.1.reference.record.uuidString < $1.1.reference.record.uuidString : $0.0 > $1.0
        }.prefix(2).map(\.1)
    }

    var local: Suggestion {
        let step = Step(action: preferred == .explore && targets.isEmpty ? .clarify : preferred)
        if hint { return Suggestion(suffix: continuation, next: [step]) }
        var actions = [step]
        if let target = targets.first, preferred == .explore {
            actions[0] = explore(target)
        }
        if let target = targets.first(where: { ["Theorem", "Proof", "Definition", "conversation"].contains($0.role) }),
           preferred != .explore {
            actions.append(explore(target))
        } else {
            actions.append(Step(action: preferred == .example ? .hint : .example))
        }
        return Suggestion(suffix: continuation ?? fallback, next: actions)
    }

    private func explore(_ target: Target) -> Step {
        Step(action: .explore, target: target.reference, title: target.title)
    }

    var continuation: String? {
        let text = request.question.trimmed.lowercased()
        if text.isEmpty { return emptyDraft }
        guard !text.hasSuffix("?"), !text.hasSuffix("."), !text.hasSuffix("!") else { return nil }
        if hint {
            if text.hasSuffix("what to fix") { return " first?" }
            if text.hasSuffix("about") || text.hasSuffix("for") { return " the first step." }
            if text.hasSuffix("hint") { return " without giving away the solution." }
            return nil
        }
        if text.hasSuffix("in") && preferred == .formalize { return " Lean." }
        if text.hasSuffix("why") { return " this step is necessary?" }
        if text.hasSuffix("why do we divide by") { return " this factor?" }
        if text.hasSuffix("how") { return " this follows from the definition?" }
        if text.hasSuffix("using") || text.hasSuffix("with") { return " a concrete example." }
        if text.hasSuffix("an") { return " example?" }
        if text.hasSuffix("what is") { return " the point of this step?" }
        if text.hasSuffix("in its own") { return " chat?" }
        if text.hasSuffix("from") { return " first principles." }
        if text.hasSuffix("show me") { return " with numbers." }
        if text.hasSuffix("where") { return " my reasoning breaks down?" }
        if text.hasSuffix("explain") { return " why this works." }
        if text.hasSuffix("the"), let target = targets.first,
           ["Theorem", "Definition", "Proof"].contains(target.role) { return " " + target.role.lowercased() + "?" }
        return nil
    }
}
