import Foundation

struct ReadingAssignment: Decodable {
    let title: String
    let record: UUID
    let revision: String
    var page: Int?
    var through: Int?
    var stopBefore: String?
    var unit: UUID?

    func resolve(in state: LibraryState) throws -> CourseReading {
        guard let item = state.current[record], item.revision == revision else {
            throw Problem.message("Reopen the current edition before assigning a reading.")
        }
        let start = item.reference(page: page, unit: unit)
        let entry = CourseReading(title: title.trimmed, start: start, through: through, stopBefore: stopBefore?.nonempty)
        guard entry.source(in: state) != nil else {
            throw Problem.message("Check the title, source and assigned pages. PDFs need a first and last page, text needs neither.")
        }
        return entry
    }
}

struct ReadingPart: Codable, Hashable, Identifiable {
    var record: UUID
    var revision: String
    var unit: UUID?
    var page: Int?
    var id: Self { self }

    func resolve(in state: LibraryState) throws -> (Reference, String) {
        guard let item = state.current[record], !item.record.archived, item.revision == revision,
              let book = item.record.content.source else { throw Problem.message("Choose a current source revision.") }
        let chapter = book.units.first { $0.id == unit }
        let number = page ?? chapter?.first ?? 1
        guard (unit == nil || chapter != nil), number > 0, number <= max(book.pages, 1),
              chapter.map({ $0.first <= number && number <= $0.last }) ?? true else {
            throw Problem.message("Choose a page inside this edition and unit.")
        }
        return (item.reference(page: number, unit: unit), chapter?.title ?? "\(item.title) · p. \(number)")
    }
}

extension LibraryState {
    func appendingPath(to item: Saved, parts: [ReadingPart], together: Bool, reason: String, operation: UUID) throws -> Record {
        var record = item.record
        guard case .goal(var goal) = record.content, current[item.id]?.revision == item.revision,
              !parts.isEmpty, parts.count <= (together ? 4 : 40) else {
            throw Problem.message("Check the goal and choose up to 40 steps or four readings together.")
        }
        let values = try parts.map { try $0.resolve(in: self) }
        guard Set(values.map(\.0)).count == values.count else { throw Problem.message("Choose distinct readings.") }
        for (index, value) in values.enumerated() {
            let others = together && values.count > 1 ? values.dropFirst().map(\.0) : nil
            goal.path.append(Milestone(id: operation.derived("step/\(index)"), title: value.1,
                                       reason: reason.trimmed, source: value.0, companions: others))
            if together { break }
        }
        record.content = .goal(goal)
        return record
    }

    struct ReadingEntry: Identifiable, Encodable {
        let title: String
        let document: Reference
        let source: Reference
        let goals: [UUID]
        let origin: UUID?
        let earlierEdition: Bool
        var id: Reference { document }
    }

    func previousReadings(_ target: Reference) -> [ReadingEntry] {
        let unit = current[target.record]?.record.content.source?.units.first { $0.id == target.unit }
        var rows: [ReadingEntry] = []
        for item in active {
            let start = rows.count
            for step in item.record.content.goal?.path ?? [] {
                for entry in step.assignments ?? [] where entry.start.record == target.record {
                    guard let book = entry.source(in: self), book.revision == target.revision else { continue }
                    if let unit, entry.pages?.overlaps(unit.first...unit.last) != true { continue }
                    if target.page != nil && !entry.contains(target) { continue }
                    let ref = target.page.map { book.reference(page: $0, unit: entry.start.unit) } ?? entry.start
                    rows.append(ReadingEntry(title: step.title + " · " + entry.title, document: item.reference(block: step.id),
                                             source: ref, goals: item.record.goals, origin: nil, earlierEdition: false))
                    break
                }
            }
            for group in item.record.readingGroups {
                if group.fallback && rows.count > start { continue }
                guard let ref = group.refs.first(where: { link in
                    guard link.record == target.record else { return false }
                    if target.page == nil && unit == nil { return true }
                    let location = target.sourceDigest == link.sourceDigest ? link : current[link.record]?.readingLocation(for: link)
                    guard let location, location.sourceDigest == target.sourceDigest else { return false }
                    if let unit {
                        return location.unit == unit.id || location.page.map { unit.first <= $0 && $0 <= unit.last } == true
                    }
                    return target.page == location.page
                }) else { continue }
                rows.append(ReadingEntry(title: group.title?.nonempty ?? item.title, document: item.reference(block: group.block),
                                         source: ref, goals: item.record.goals, origin: group.origin,
                                         earlierEdition: ref.sourceDigest != target.sourceDigest))
            }
        }
        return rows
    }
}

extension Goal {
    var summaryWithPath: String { outline(includeReferences: true) }

    func outline(includeReferences: Bool, excluding: Set<UUID> = []) -> String {
        let overview = [objective, notation, decisions, progress, questions, guidance].compactMap(\.nonempty)
        let steps = path.enumerated().map { index, step in
            let heading = "\(index + 1). \(step.title) · \(step.stage.rawValue) · \(step.author)" +
                (includeReferences ? " · \(step.id)" : "")
            let refs = [step.source].compactMap { $0 } + (step.companions ?? [])
            let readings = refs.filter { !excluding.contains($0.record) }.map {
                "\($0.sourceTitle ?? (includeReferences ? $0.record.uuidString : "Source")) \($0.locator)" +
                    (includeReferences ? " @ \($0.revision)" : "")
            }
            let list = (step.assignments ?? []).filter { !excluding.contains($0.start.record) }.map { entry in
                "Assigned · \(entry.title) · \(entry.location)" + (entry.stopBefore.map { " · Stop before “\($0)”" } ?? "") +
                    (includeReferences ? " · \(entry.start.record) @ \(entry.start.revision)" : "")
            }
            let details = [heading] + [step.reason].compactMap(\.nonempty)
            return (details + readings + list).joined(separator: "\n")
        }
        return (overview + steps).joined(separator: "\n\n")
    }
}


extension Record {
    struct ReadingGroup {
        var refs: [Reference]
        var block: UUID?
        var title: String?
        var origin: UUID?
        var fallback = false
    }

    var readingGroups: [ReadingGroup] {
        switch content {
        case .note(let note):
            let sections = note.blocks.map { section in
                ReadingGroup(refs: section.citations + section.premises.map(\.current), block: section.id,
                             title: title + " · " + section.role.rawValue, origin: note.originGoal)
            }
            return sections + [ReadingGroup(refs: note.sources, origin: note.originGoal, fallback: true)]
        case .conversation(let chat):
            let origin = chat.origin.map { [ReadingGroup(refs: [$0], fallback: true)] } ?? []
            return origin + chat.turns.map { ReadingGroup(refs: [$0.passage].compactMap { $0 } + ($0.companions ?? []), block: $0.id, title: $0.question) }
        case .annotation(let mark): return [ReadingGroup(refs: [mark.passage])]
        case .exercise(let work):
            return [ReadingGroup(refs: ([work.source] + work.attempts.map(\.source)).compactMap { $0 })]
        case .project(let project): return [ReadingGroup(refs: [project.basis].compactMap { $0 })]
        case .goal(let goal):
            let path = goal.path.flatMap { [$0.source].compactMap { $0 } + ($0.companions ?? []) }
            return [ReadingGroup(refs: path + [goal.syllabus].compactMap { $0 })]
        default: return []
        }
    }
}
