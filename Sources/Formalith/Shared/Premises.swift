import Foundation

struct SectionID: Hashable, Codable, Sendable {
    var note: UUID
    var block: UUID
}

struct ReviewStep: Identifiable, Hashable, Codable, Sendable {
    struct ID: Hashable { let note, block, use: UUID }
    var id: ID { ID(note: note, block: block, use: premise.id) }
    var note: UUID
    var base: String
    var block: UUID
    var statement: String
    var premise: Premise
    var changed: Reference?
    var basis: Premise.Basis?
    var issue: String?
    var waitingOn: [Reference] = []
    var check: String? { try? Codec.encode(self).digest }

    var gap: String? {
        guard let last = premise.assessments.last, last.unresolved == true, let previous = last.basis,
              previous.step == basis?.step, previous.source == basis?.source, previous.assumptions == basis?.assumptions else { return nil }
        return last.evidence
    }

    var reason: String {
        var parts = [issue, premise.reason, premise.requirement, gap].compactMap { $0 }
        if !waitingOn.isEmpty { parts.insert("An earlier step needs independent support.", at: 0) }
        return parts.joined(separator: " ")
    }
}

private extension Block {
    var claimDigest: String { (role.rawValue + "\n" + text).utf8Data.digest }
}

extension LibraryState {
    private func conditions(_ owner: Saved, _ target: Saved, _ block: Block, _ source: String) -> Premise.Basis? {
        let ids = Set(owner.record.goals + target.record.goals).sorted { $0.uuidString < $1.uuidString }
        var goals = [Reference]()
        var context = [String]()
        for id in ids {
            guard let item = current[id], case .goal(let goal) = item.record.content,
                  conflicts[id] == nil, waiting[id] == nil else { return nil }
            goals.append(item.ref)
            context += [id.uuidString, goal.notation, goal.decisions]
        }
        guard let digest = try? Codec.encode(context).digest else { return nil }
        return Premise.Basis(step: block.claimDigest, source: source, assumptions: digest, goals: goals)
    }

    private func updated(_ ref: Reference, _ target: Saved) -> (Reference, String)? {
        let record = target.record
        switch record.content {
        case .note(let note) where ref.block != nil:
            guard let part = note.blocks.first(where: { $0.id == ref.block }) else { return nil }
            return (target.reference(block: part.id, quote: part.text), part.claimDigest)
        case .exercise(let exercise) where ref.block != nil:
            guard let attempt = exercise.attempts.first(where: { $0.id == ref.block }) else { return nil }
            return (target.reference(block: attempt.id, quote: attempt.summary), attempt.summary.utf8Data.digest)
        case .source(let source) where ref.sourceDigest != nil:
            guard let digest = source.original else { return nil }
            if let link = source.link(for: ref), case .original = link.route, let prior = ref.sourceDigest {
                return (ref, "retained/" + prior + "/" + digest)
            }
            guard source.original == ref.sourceDigest || target.readingLocation(for: ref) != nil else { return nil }
            var refreshed = target.readingLocation(for: ref) ?? ref
            let transcript = refreshed.page.flatMap(source.transcription)?.text
            refreshed.revision = target.revision
            refreshed.sourceTitle = target.title
            if let transcript { refreshed.quote = transcript.clipped(4000) }
            return (refreshed, digest + (transcript?.utf8Data.digest ?? ""))
        case .project(let project):
            guard ref.file.map({ project.files[$0] != nil }) ?? true else { return nil }
            return (target.reference(file: ref.file, line: ref.line, quote: ref.file.flatMap { project.files[$0]?.text }?.clipped(4000) ?? ""),
                    target.revision)
        default:
            return (target.reference(quote: record.text.clipped(5000)), record.text.utf8Data.digest)
        }
    }

    private func check(owner: Saved, block: Block, premise: Premise) -> ReviewStep {
        let ref = premise.current
        var step = ReviewStep(note: owner.id, base: owner.revision, block: block.id, statement: block.text, premise: premise)
        guard available(ref), let target = current[ref.record], !target.record.archived,
              conflicts[ref.record] == nil, waiting[ref.record] == nil,
              let (fresh, digest) = updated(ref, target), let basis = conditions(owner, target, block, digest) else {
            if current[ref.record]?.record.content.source?.link(for: ref)?.route == .choose {
                step.issue = "Compare the cited page with the new edition before assessing this step."
            } else {
                step.issue = "The premise or its assumptions are unavailable or unresolved."
            }
            return step
        }
        step.basis = basis
        if let previous = premise.accepted?.basis ?? premise.basis {
            if previous.source != basis.source {
                step.issue = digest.hasPrefix("retained/") ? "Check this application against the retained earlier edition." : "The premise changed."
            }
            else if previous.assumptions != basis.assumptions { step.issue = "Check the notation and decisions in the linked goals." }
            else if previous.step != basis.step { step.issue = "The step using this premise changed." }
        } else if ref.revision != target.revision {
            let samePassage = ref.block != nil && ref.quote == fresh.quote
            if ref.sourceDigest != fresh.sourceDigest || (!samePassage && ref.sourceDigest == nil) { step.issue = "The premise changed." }
        }
        if step.issue != nil { step.changed = fresh }
        return step
    }

    var reviewSteps: [ReviewStep] {
        var uses: [ReviewStep] = []
        var incoming: [SectionID: [SectionID]] = [:]
        var counts: [SectionID: Int] = [:]
        var blocked = Set<SectionID>()
        for item in active {
            guard case .note(let note) = item.record.content else { continue }
            for block in note.blocks where !block.premises.isEmpty {
                let step = SectionID(note: item.id, block: block.id)
                for premise in block.premises {
                    let use = check(owner: item, block: block, premise: premise)
                    uses.append(use)
                    if use.issue != nil { blocked.insert(step) }
                    if let id = premise.current.block {
                        let source = SectionID(note: premise.current.record, block: id)
                        incoming[source, default: []].append(step)
                        counts[step, default: 0] += 1
                    }
                }
            }
        }
        var ready = incoming.keys.filter { counts[$0] == nil && !blocked.contains($0) }
        while let source = ready.popLast() {
            for dependent in incoming[source] ?? [] {
                counts[dependent, default: 0] -= 1
                if counts[dependent] == 0 && !blocked.contains(dependent) { ready.append(dependent) }
            }
        }
        return uses.compactMap { use in
            var result = use
            let ref = use.premise.current
            if let id = ref.block {
                let source = SectionID(note: ref.record, block: id)
                if blocked.contains(source) || counts[source, default: 0] > 0 {
                    result.waitingOn = [current[source.note]?.reference(block: id) ?? ref]
                }
            }
            return result.issue == nil && result.waitingOn.isEmpty ? nil : result
        }
    }

    func bindingPremise(to item: Saved, block: UUID, reference: Reference, reason: String,
                        requirement: String? = nil, id: UUID = UUID()) throws -> Record {
        var record = item.record
        guard case .note(var note) = record.content, let index = note.blocks.firstIndex(where: { $0.id == block }),
              reference.record != item.id || (reference.block != nil && reference.block != block),
              let reason = reason.nonempty, let target = current[reference.record],
              target.revision == reference.revision, !target.record.archived,
              conflicts[target.id] == nil, waiting[target.id] == nil,
              let (_, digest) = updated(reference, target),
              let basis = conditions(item, target, note.blocks[index], digest) else {
            throw Problem.message("Choose a current, available premise, a different step and a reason for using it.")
        }
        note.blocks[index].premises.append(Premise(id: id, reference: reference, reason: reason,
                                                   requirement: requirement?.nonempty, basis: basis))
        record.content = .note(note)
        return record
    }

    func assessing(_ id: ReviewStep.ID, base: String, check: String, evidence: String, unresolved: Bool = false) throws -> Record {
        guard let step = reviewSteps.first(where: { $0.id == id }), step.check == check,
              step.base == base, step.waitingOn.isEmpty, let fresh = step.changed,
              let basis = step.basis, let evidence = evidence.nonempty,
              var record = current[id.note]?.record, case .note(var note) = record.content,
              let i = note.blocks.firstIndex(where: { $0.id == id.block }),
              let j = note.blocks[i].premises.firstIndex(where: { $0.id == id.use }) else {
            throw Problem.message("Review the latest step and resolve any earlier dependencies before recording evidence.")
        }
        note.blocks[i].premises[j].assessments.append(.init(reference: fresh, evidence: evidence, basis: basis, unresolved: unresolved))
        record.content = .note(note)
        return record
    }
}
