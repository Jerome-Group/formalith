import Foundation
import Providers

struct StudyHome {
    let goal: UUID
    let subjects: [UUID]
    let title: String
    let pending: Bool
    let reading: Reference?
}

extension WorkspaceTools {
    var goalID: UUID? { home?.goal ?? context.goal }
    var goalIDs: [UUID] { goalID.map { [$0] } ?? [] }

    func organize(_ input: ProviderJSON, reason: String) async throws -> String {
        let kind = input["kind"].string?.lowercased() ?? "study"
        guard kind == "course" || kind == "study" else { throw Problem.message("Choose Course or Study for a new plan.") }
        let title = try input.requiredValue("goal").trimmed
        let objective = try input.requiredValue("objective").trimmed
        let steps = try input.requiredValue("steps").split(separator: "\n").compactMap { String($0).nonempty }
        let parent = question?.mayAddSubject == false ? nil : input["subject"].string?.nonempty
        let child = question?.mayAddSubfield == false ? nil : input["subfield"].string?.nonempty
        guard (1...16).contains(steps.count), child == nil || parent != nil,
              [title, parent, child].compactMap({ $0 }).allSatisfy({ $0.count <= 180 }) else {
            throw Problem.message("Give a short goal and 1 to 16 steps. A subfield needs a subject.")
        }
        if let home {
            return home.pending ? "Awaiting review of the study plan." : try describe(library.get(home.goal))
        }
        let state = try library.read()
        let material = try await studyMaterial(input, reason: reason)
        let source = material?.item
        let reading = source?.record.content.source
        let plan: [Milestone]
        if steps == ["@sections"] {
            guard let source, let reading, !reading.units.isEmpty, reading.units.count <= 80 else {
                throw Problem.message("Choose a source with 1–80 sections, or name the desired steps and PDF pages.")
            }
            plan = try reading.units.map { unit in
                let ref = source.reference(page: unit.first, unit: unit.id)
                guard source.contains(ref) else { throw Problem.message("The outline has an unavailable section.") }
                return Milestone(title: unit.title, source: ref, author: "Agent")
            }
        } else {
            plan = try steps.enumerated().map { offset, line in
                let parts = line.components(separatedBy: " | ")
                let prefix = parts.count > 1 ? parts[0].trimmed : ""
                let numbered = Int(prefix)
                let page = material == nil && numbered == offset + 1 ? nil : numbered
                let section = line.firstMatch(of: #/§\s*(\d+(?:\.\d+)*)\b/#).map { String($0.1) }
                let usesPrefix = numbered != nil || prefix.hasPrefix("§")
                guard let name = (usesPrefix ? parts.dropFirst().joined(separator: " | ") : line).nonempty else {
                    throw Problem.message("Give each step a title.")
                }
                var ref: Reference?
                if page != nil || section != nil {
                    ref = try material?.target(page: page, section: section)
                    if ref == nil { throw Problem.message("Supply the source record for a page or section.") }
                } else if offset == 0 { ref = material?.reference }
                return Milestone(title: name, source: ref, author: "Agent")
            }
        }

        var existing: Saved?
        if let id = context.goal {
            let current = try await read(id, reason: reason)
            guard current.revision == context.revisions[id] || current.revision == changes[id] else {
                throw Problem.message("This goal changed. Reopen the current plan.")
            }
            existing = current
        }
        var subjects = existing?.record.subjects ?? []
        if subjects.isEmpty, let parent {
            let root = try await studySubject(parent, parent: nil, reason: reason)
            if let child { subjects = [try await studySubject(child, parent: root, reason: reason)] }
            else { subjects = [root] }
        }
        if existing == nil, options.access == .full {
            let matches = state.records(.goal).filter {
                available($0.id) && $0.title.caseInsensitiveCompare(title) == .orderedSame &&
                    $0.record.subjects == subjects && $0.record.content.goal?.parent == nil
            }
            guard matches.count <= 1 else { throw Problem.message("Several goals match. Open the intended goal first.") }
            existing = matches.first
        }
        let notation = input["notation"].string?.trimmed ?? ""
        var goal = existing?.record.content.goal ?? Goal(kind: kind == "course" ? .course : .study)
        let changedPurpose = !goal.objective.isEmpty && goal.objective != objective
        let changedNotation = !notation.isEmpty && !goal.notation.isEmpty && goal.notation != notation
        if existing != nil, context.goal == nil, changedPurpose || changedNotation {
            throw Problem.message("A different study uses this name. Choose a distinct title or open that goal.")
        }
        if goal.objective.isEmpty { goal.objective = objective }
        if goal.notation.isEmpty { goal.notation = notation }
        if goal.path.isEmpty { goal.path = plan }
        if goal.primarySource == nil, reading != nil { goal.primarySource = source?.id }
        var record = existing?.record ?? Record(title: title, content: .goal(goal))
        record.subjects = subjects
        record.content = .goal(goal)
        let saved: Saved
        if let existing, record == existing.record {
            saved = existing
        } else {
            saved = try await publish(record, target: existing?.ref, reason: reason, role: "plan")
        }
        home = StudyHome(goal: record.id, subjects: subjects, title: record.title, pending: saved.kind == .proposal, reading: material?.reference)
        if let source, reading != nil, source.revision == state.current[source.id]?.revision,
           !source.record.goals.contains(record.id) {
            var filed = source.record
            filed.goals.append(record.id)
            if filed.subjects.isEmpty { filed.subjects = subjects }
            _ = try await publish(filed, target: source.ref, reason: reason, role: "filing")
        }
        return describe(saved) + "\nThis turn’s drafts use this goal. Existing steps and notation were preserved."
    }

    private func studySubject(_ title: String, parent: UUID?, reason: String) async throws -> UUID {
        let state = try library.read()
        let matches = state.records(.subject).filter {
            available($0.id) && (options.access == .full || context.revisions[$0.id] == $0.revision)
                && $0.title.caseInsensitiveCompare(title) == .orderedSame && $0.record.content.subject?.parent == parent
        }
        guard matches.count <= 1 else { throw Problem.message("Several subjects match. Choose a distinct home.") }
        if let first = matches.first { return first.id }
        let record = Record(title: title, content: .subject(Subject(parent: parent)))
        _ = try await publish(record, reason: reason, role: "subject")
        return record.id
    }

    func saveExercise(_ input: ProviderJSON, reason: String) async throws -> String {
        let title = try input.requiredValue("title")
        let prompt = try input.requiredValue("prompt")
        let hints = (input["hints"].string ?? "").split(separator: "\n").compactMap { String($0).nonempty }
        let material = try await studyMaterial(input, reason: reason)
        let raw = input["page"].string?.nonempty
        let page = raw.flatMap(Int.init)
        let section = input["section"].string?.replacingOccurrences(of: "§", with: "").nonempty
        guard raw == nil || page != nil else { throw Problem.message("Use a numbered PDF page.") }
        guard material != nil || page == nil && section == nil else { throw Problem.message("Choose a source for this exercise.") }
        let ref = try material?.target(page: page, section: section)
        let exercise = Exercise(prompt: prompt, hints: hints, source: ref)
        let record = Record(title: title, content: .exercise(exercise), goals: goalIDs)
        return try await saveDraft(record, reason: reason)
    }

    func saveDraft(_ record: Record, reason: String) async throws -> String {
        if let goalID, let same = try library.read().records(record.kind, goal: goalID).first(where: {
            available($0.id) && (options.access == .full || context.revisions[$0.id] == $0.revision || changes[$0.id] != nil) &&
            $0.title == record.title && $0.record.text == record.text &&
            $0.record.content.note?.matchesDraft(record.content.note) != false &&
            $0.record.content.exercise?.source == record.content.exercise?.source &&
            $0.record.content.exercise?.hints == record.content.exercise?.hints
        }) {
            return "Already in this study. " + describe(same)
        }
        return try await describe(publish(record, reason: reason, role: "draft"))
    }
}

private extension Note {
    func matchesDraft(_ other: Note?) -> Bool {
        guard let other, type == other.type, originGoal == other.originGoal, sources == other.sources else { return false }
        return blocks.elementsEqual(other.blocks) {
            $0.role == $1.role && $0.text == $1.text && $0.citations == $1.citations && $0.inlineLinks == $1.inlineLinks
        }
    }
}

private struct StudyMaterial {
    let item: Saved
    let reference: Reference

    func target(page: Int?, section: String?) throws -> Reference {
        guard page != nil || section != nil else { return reference }
        let choices = item.pageTargets(number: page, physical: true, section: section)
        guard choices.count == 1, let target = choices.first, item.contains(target) else {
            throw Problem.message("Choose a single PDF page and a section containing that page in the supplied source.")
        }
        return target
    }
}

private extension WorkspaceTools {
    func studyMaterial(_ input: ProviderJSON, reason: String) async throws -> StudyMaterial? {
        let anchor = home?.reading ?? context.selection
        if let key = input["record"].string?.nonempty {
            guard let id = UUID(uuidString: key), available(id) else { throw Problem.message("Choose an available source.") }
            if id != anchor?.record {
                let item = try await read(id, reason: reason)
                guard item.kind == .source else { throw Problem.message("Choose a source record.") }
                return StudyMaterial(item: item, reference: item.ref)
            }
        }
        guard let anchor else { return nil }
        let item = try library.dereference(anchor)
        guard item.contains(anchor) else { throw Problem.message("This study reference is no longer available.") }
        return StudyMaterial(item: item, reference: anchor)
    }
}
