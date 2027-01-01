import Foundation

extension Turn {
    func intersects(_ ids: Set<UUID>) -> Bool {
        guard !ids.isEmpty else { return false }
        if let consultedRecords, !ids.isDisjoint(with: consultedRecords) { return true }
        let evidence = [passage, annotation, sketch].compactMap { $0 } + (companions ?? []) + context
        if evidence.contains(where: { ids.contains($0.record) }) { return true }
        if (changes ?? []).contains(where: { ids.contains($0.saved.record) }) { return true }
        return (inlineLinks ?? []).flatMap(\.targets).contains { ids.contains($0.record) }
    }
}

extension ContextManifest {
    func discussion(_ previous: Saved?, index: inout CitationIndex) -> String {
        guard let previous, let chat = previous.record.content.conversation else { return "" }
        var remaining = 10_000
        var rows: [String] = []
        var seen = Set<String>()
        let material = text
        for (offset, turn) in chat.turns.suffix(12).reversed().enumerated() {
            guard remaining > 180, !turn.isSavedQuestion, turn.status == .finished || turn.status == .stale,
                  !turn.intersects(excluded ?? []) else { continue }
            let key = "H\(offset + 1)"
            let prompt = turn.question.clipped(min(1200, remaining / 3))
            let length = min(offset < 2 ? 4_000 : 980, remaining - prompt.count - 80)
            var reply = turn.answer.clipped(length)
            if reply.count > 100 && material.contains(reply) { reply = "Already included in the study record." }
            else {
                for link in turn.inlineLinks ?? [] where link.text.hasPrefix("[[") {
                    reply = reply.replacingOccurrences(of: link.text, with: link.label)
                }
            }
            let exchange = "Learner: \(prompt)\nPrior response (\(turn.status.rawValue)): \(reply.clipped(length))"
            guard seen.insert(exchange).inserted else { continue }
            rows.append("[[\(key)]] " + exchange)
            index.add(previous, at: previous.reference(block: turn.id), key: key)
            remaining -= exchange.count + key.count + 8
        }
        return rows.reversed().joined(separator: "\n\n")
    }
}

extension Question {
    private var normalized: String {
        text.lowercased().replacingOccurrences(of: "’", with: "'")
    }

    var actionRequest: String {
        guard selection != nil, [.teach, .proof, .example, .hint].contains(mode) else { return normalized }
        return normalized
            .replacing(#/\blink (?:back )?to (?:the |this |my )?(?:selected |attached )?(?:exercise|problem|question|page|material|source|passage)\b/#, with: "cite the selection")
            .replacing(#/\blink (?:each|every|the) (?:key )?(?:claim|result|step|statement)s? to (?:its|the|their) (?:source )?pages?\b/#, with: "cite each result")
            .replacing(#/\blink (?:each |every |the )?(?:relevant |corresponding )?pages?\b(?=\s*(?:[,.!?]|$))/#, with: "cite pages")
    }

    private var exclusions: Set<String> {
        var result = Set<String>()
        for match in normalized.matches(of: #/\bno\s+([^.!?;\n]{1,140})/#) {
            for item in match.1.split(separator: #/\s*(?:,\s*(?:or |and )?|\s+or\s+|\s+and\s+)/#) {
                let term = String(item).trimmed
                guard term.contains(#/^(?:(?:new|more|extra|additional|other|further|code|study) )?(?:notes?|drafts?|edits?|changes?|updates?|files?|actions?|execution|runs?|computations?|calculations?)$/#) else { break }
                result.insert(term)
            }
        }
        return result
    }

    private var requestsHintOnly: Bool {
        text.asksForHint
    }

    private var requestsAction: Bool {
        normalized.contains(#/(?:^|[,;.!?\n]|\b(?:and|then|also)\b)\s*(?:(?:can|could|would) you\s+)?(?:(?:please|also)\s+)?(?:create|add|save|file|record|edit|formalize|formalise|run|compute|calculate|plan|update|keep|attach|link)\b/#)
    }

    var readOnly: Bool {
        (requestsHintOnly && !requestsAction) || normalized.contains(#/\b(?:do not|don't|never) (?:save|edit|modify|change) (?:anything(?! else)|any files|the workspace)\b|\b(?:read[ -]only|no (?:edits|changes)(?: to the workspace)?|without (?:saving|editing) anything|(?:do not|don't|never) (?:save|edit)(?=[.!?,]|$))\b/#)
    }

    var limitsExtras: Bool {
        exclusions.contains(where: { $0.contains(#/^(other|additional|extra|further) /#) }) ||
        normalized.contains(#/\b(?:no (?:other|additional|extra|further) (?:changes?|edits?|updates?|actions?|files?)|nothing else|and that['’]s all|do not (?:save|change|edit|create|add) anything else)\b/#)
    }

    var mayAddSubject: Bool {
        !limitsExtras || normalized.contains(#/\b(?:subject|sub[- ]?field|topic|discipline|under)\b/#)
    }

    var mayAddSubfield: Bool {
        !limitsExtras || normalized.contains(#/\b(?:sub[- ]?field|sub[- ]?topic|sub[- ]?subject)\b/#)
    }

    private var forbidsNotes: Bool {
        exclusions.contains(where: { $0.contains(#/\b(notes?|drafts?)$/#) }) ||
        normalized.contains(#/\bno (?:new |more |extra |study )?(?:notes?|drafts?)\b|\b(?:do not|don't|never|without|avoid)\b(?:[^.!?;\n]{0,90},\s*(?:or )?|\s+)(?:creat(?:e|ing)|add(?:ing)?|writ(?:e|ing)|sav(?:e|ing)|mak(?:e|ing)|fil(?:e|ing)|record(?:ing)?) (?:(?:a|an|any|new|another|more|extra|separate|study|guided) )*(?:notes?|drafts?)\b/#)
    }

    private var requestsPremise: Bool {
        let subject = normalized.contains(#/\b(?:premises?|dependenc(?:y|ies)|depends? on|relies on|assumptions?)\b/#)
        guard subject else { return false }
        let prompt = normalized.contains(#/\b(?:premises?|dependenc(?:y|ies)|depends? on|relies on)\b/#) ? normalized : actionRequest
        let action = prompt.contains(#/\b(?:record|save|track|register|attach|bind|add|link|mark|set|encode|treat|flag)\b/#)
        return action && !normalized.contains(#/\b(?:do not|don't|never|without) (?:record|save|track|register|attach|bind|add|link|mark|set|encode|treat|flag)/#)
    }

    var allowsPredictions: Bool { mode != .hint && !requestsHintOnly && !readOnly && !limitsExtras }

    func allowsTool(_ name: String) -> Bool {
        if ["search_workspace", "read_passage"].contains(name) { return true }
        if WorkspaceTools.directoryTools.contains(name) || WorkspaceTools.settingsTools.contains(name) {
            guard workspaceChat, mode != .hint, !requestsHintOnly else { return false }
            if WorkspaceTools.directoryTools.contains(name), options.access != .full { return false }
            if name == "workspace_index" || name == "setting_catalog" { return true }
            if name == "create_subject" && !mayAddSubject { return false }
            if name == "change_setting" && normalized.contains(#/\b(?:no|do not change|don't change|keep my) (?:app )?settings\b/#) { return false }
        }
        if readOnly { return false }
        if name == "save_note" {
            guard !forbidsNotes else { return false }
            return !limitsExtras || normalized.contains(#/\b(?:notes?|drafts?|proofs?|theorems?|claims?|lemmas?|examples?|definitions?|notation|assumptions?|observations?|counterexamples?|journal|remarks?)\b/#)
        }
        if name == "bind_premise" { return requestsPremise }
        if name == "edit_text", normalized.contains(#/\b(?:do not|don't|never) (?:change|modify|edit|replace|rewrite) (?:the |any )?(?:text|wording|content)\b/#) { return false }
        if ["find_literature", "keep_source"].contains(name) { return options.literature }
        if ["lean_goals", "calculate", "run_project"].contains(name) {
            guard !exclusions.contains(where: { $0.contains(#/\b(execution|runs?|computations?|calculations?)$/#) }) else { return false }
            return !normalized.contains(#/\b(?:(?:do not|don't|never) (?:run|execute|compute|calculate)|no (?:code execution|runs?|computations?|calculations?)|without (?:running|executing))\b/#)
        }
        return true
    }

    var retainDraft: Bool {
        !workspaceChat && mode != .hint && !requestsHintOnly && !readOnly && !limitsExtras && !forbidsNotes && !normalized.contains(#/\b(?:do not|don't|never) (?:save|file|retain|record)\b|\bno (?:edits|notes|(?:new )?drafts)\b/#)
    }
}

extension Record {
    func refers(to excluded: Set<UUID>) -> Bool {
        guard !excluded.isEmpty else { return false }
        func blocked(_ ref: Reference) -> Bool { excluded.contains(ref.record) }
        switch content {
        case .note(let note):
            return note.sources.contains(where: blocked) || note.blocks.contains { block in
                block.citations.contains(where: blocked) || block.premises.contains { blocked($0.reference) || blocked($0.current) } ||
                    (block.inlineLinks ?? []).flatMap(\.targets).contains(where: blocked)
            }
        case .conversation(let chat): return chat.origin.map(blocked) == true || chat.turns.contains { $0.intersects(excluded) }
        case .annotation(let mark):
            return blocked(mark.passage) || mark.reply.map(blocked) == true || mark.conversation.map(excluded.contains) == true
        case .relation(let link): return blocked(link.from) || blocked(link.to)
        case .exercise(let exercise):
            return exercise.source.map(blocked) == true || exercise.attempts.contains { $0.source.map(blocked) == true }
        case .project(let project):
            return project.basis.map(blocked) == true || project.paperReadings?.contains(where: blocked) == true ||
                project.citations.contains { blocked($0.source) || blocked($0.current) }
        case .result(let result): return result.input.map(blocked) == true
        default: return false
        }
    }
}
