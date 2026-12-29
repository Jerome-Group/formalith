import Foundation
import Providers

struct StudyHome {
    let goal: UUID
    let subjects: [UUID]
    let pending: Bool
}

extension WorkspaceTools {
    var goalID: UUID? { home?.goal ?? context.goal }
    var goalIDs: [UUID] { goalID.map { [$0] } ?? [] }

    func organize(_ input: ProviderJSON, reason: String) async throws -> String {
        let title = try input.requiredValue("goal").trimmed
        let objective = try input.requiredValue("objective").trimmed
        let steps = try input.requiredValue("steps").split(separator: "\n").compactMap { String($0).nonempty }
        let parent = input["subject"].string?.nonempty
        let child = input["subfield"].string?.nonempty
        guard (1...16).contains(steps.count), child == nil || parent != nil,
              [title, parent, child].compactMap({ $0 }).allSatisfy({ $0.count <= 180 }) else {
            throw Problem.message("Give a short goal and 1 to 16 steps. A subfield needs a subject.")
        }
        if let home {
            return home.pending ? "Awaiting review of the study plan." : try describe(library.get(home.goal))
        }
        let state = try library.read()
        let source = try context.selection.map { try library.dereference($0) }
        let reading = source?.record.content.source
        let plan = try steps.enumerated().map { offset, line in
            let parts = line.components(separatedBy: " | ")
            let page = Int(parts.first ?? "")
            var ref: Reference?
            if let page, parts.count > 1 {
                guard let source, let reading, (1...reading.pages).contains(page) else {
                    throw Problem.message("Use a PDF page of the attached edition, or omit the page prefix.")
                }
                let units = reading.units.filter { $0.first <= page && page <= $0.last }
                ref = source.reference(page: page, unit: units.count == 1 ? units[0].id : nil)
            } else if offset == 0 {
                ref = context.selection
            }
            let name = page != nil && parts.count > 1 ? parts.dropFirst().joined(separator: " | ") : line
            guard let name = name.nonempty else { throw Problem.message("Give each step a title.") }
            return Milestone(title: name, reason: reason, source: ref, author: "Agent")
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
        var goal = existing?.record.content.goal ?? Goal()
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
        home = StudyHome(goal: record.id, subjects: subjects, pending: saved.kind == .proposal)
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
        let exercise = Exercise(prompt: prompt, hints: hints, source: context.selection)
        let record = Record(title: title, content: .exercise(exercise), goals: goalIDs)
        return try await saveDraft(record, reason: reason)
    }

    func saveDraft(_ record: Record, reason: String) async throws -> String {
        if let goalID, let same = try library.read().records(record.kind, goal: goalID).first(where: {
            available($0.id) && (options.access == .full || context.revisions[$0.id] == $0.revision || changes[$0.id] != nil) &&
            $0.title == record.title && $0.record.text == record.text &&
            $0.record.content.note?.originGoal == record.content.note?.originGoal &&
            $0.record.content.note?.sources == record.content.note?.sources &&
            $0.record.content.exercise?.source == record.content.exercise?.source &&
            $0.record.content.exercise?.hints == record.content.exercise?.hints
        }) {
            return "Already in this study. " + describe(same)
        }
        return try await describe(publish(record, reason: reason, role: "draft"))
    }
}
