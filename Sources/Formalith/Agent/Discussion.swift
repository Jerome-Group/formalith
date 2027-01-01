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
    func problemHeadings(for request: String, after turns: [Turn], text: (Int) -> String?) -> Set<Int> {
        let blocked = excluded ?? []
        guard DiscussionHistory.comparesSolutions(request), let selection, !blocked.contains(selection.record),
              let assigned = ReadingRange(images: [selection] + (companions ?? [])) else { return [] }

        func headings(_ page: Int) -> [Int] {
            guard let content = text(page) else { return [] }
            return content.prefix(32_000).matches(of: #/(?im)^[ \t]*(?:problem|question|exercise)[ \t]+#?(\d{1,4})\b(?!\.\d)/#)
                .prefix(8).compactMap { Int($0.1) }.filter { $0 > 0 }
        }
        let first = headings(assigned.pages.lowerBound)
        var numbers = Set(first)
        // A continuation may start with "(b)". Inspect just the last previously
        // supplied page, only if it directly precedes this run in the same edition.
        if first.isEmpty, let previous = turns.last, previous.status == .finished, !previous.intersects(blocked),
           let last = previous.readings.last, let page = last.page, page == assigned.pages.lowerBound - 1,
           last.record == selection.record, last.revision == selection.revision, last.unit == selection.unit,
           last.sourceDigest == selection.sourceDigest, ReadingRange(images: previous.readings) != nil,
           let number = headings(page).last {
            numbers.insert(number)
        }
        for page in assigned.pages.dropFirst() { numbers.formUnion(headings(page)) }
        return numbers.count <= 6 ? numbers : []
    }

    func discussion(_ previous: Saved?, index: inout CitationIndex, question: String = "",
                    library: Library? = nil) -> String {
        var reader: SourceReader?
        let problems = problemHeadings(for: question, after: previous?.record.content.conversation?.turns ?? []) { page in
            if reader == nil, let library, let selection,
               let source = try? library.dereference(selection).record.content.source {
                reader = try? SourceReader(library: library, source: source)
            }
            return try? reader?.text(page: page)
        }
        return discussion(previous, index: &index, question: question, problemsOnPages: problems)
    }

    func discussion(_ previous: Saved?, index: inout CitationIndex, question: String,
                    problemsOnPages: Set<Int>) -> String {
        guard let previous, let chat = previous.record.content.conversation else { return "" }
        let turns = chat.turns
        let history = DiscussionHistory(turns, question: question, source: selection?.record, problemsOnPages: problemsOnPages) {
            if focusedExercise == true {
                guard $0.passage?.record == selection?.record, $0.passage?.revision == selection?.revision,
                      $0.passage?.block == selection?.block, $0.mode == .hint else { return false }
            }
            return ($0.status == .finished || $0.status == .stale) && !$0.answer.isEmpty && !$0.intersects(excluded ?? [])
        }
        // Recovering the middle of a clipped proof can require rereading the whole chat.
        // For an exact set of page matches, fit the shorter answers first and give
        // their unused space to longer ones. Keep the same order and citation keys.
        let comparing = history.matchedAllPageProblems
        var remaining = comparing ? 26_000 : 10_000
        var rows: [(Int, String)] = []
        var seen = Set<String>()
        let material = text
        let positions = comparing
            ? history.focused.sorted { turns[$0].answer.utf8.count < turns[$1].answer.utf8.count }
            : history.focused + history.recent
        let keys = Dictionary(uniqueKeysWithValues: positions.sorted(by: >).enumerated().map { ($1, "H\($0 + 1)") })
        for (offset, position) in positions.enumerated() {
            guard remaining > 180, let key = keys[position] else { break }
            let turn = turns[position]
            let focused = offset < history.focused.count
            let allowance: Int
            if comparing { allowance = min(16_000, remaining / (positions.count - offset)) }
            else if focused { allowance = 8_000 / history.focused.count }
            else { allowance = offset < history.focused.count + 2 ? 5_280 : 1_440 }
            let room = min(remaining, allowance) - 80
            let prompt = DiscussionHistory.excerpt(turn.question, bytes: min(1_200, room / 3))
            let space = room - prompt.utf8.count
            let length = focused ? space : min(4_000, space)
            var reply = DiscussionHistory.excerpt(turn.reviewedAnswer, bytes: length)
            if !focused && reply.count > 100 && material.contains(reply) { reply = "Already included in the study record." }
            else {
                for link in turn.inlineLinks ?? [] where link.text.hasPrefix("[[") {
                    reply = reply.replacingOccurrences(of: link.text, with: link.label)
                }
            }
            let exchange = "Learner: \(prompt)\nPrior response (\(turn.status.rawValue)): \(DiscussionHistory.excerpt(reply, bytes: length))"
            guard seen.insert(exchange).inserted else { continue }
            let row = "[[\(key)]] " + exchange
            rows.append((position, row))
            index.add(previous, at: previous.reference(block: turn.id), key: key)
            remaining -= row.utf8.count + 2
        }
        return rows.sorted { $0.0 < $1.0 }.map(\.1).joined(separator: "\n\n")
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
