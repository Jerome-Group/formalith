import Foundation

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
            func add(_ refs: [Reference], at block: UUID? = nil, title: String? = nil, origin: UUID? = nil) {
                guard let ref = refs.first(where: { link in
                    guard link.record == target.record else { return false }
                    if let unit {
                        return link.unit == unit.id || link.page.map { unit.first <= $0 && $0 <= unit.last } == true
                    }
                    return target.page == nil || target.page == link.page
                }) else { return }
                rows.append(ReadingEntry(title: title?.nonempty ?? item.title, document: item.reference(block: block),
                                         source: ref, goals: item.record.goals, origin: origin,
                                         earlierEdition: ref.sourceDigest != target.sourceDigest))
            }
            switch item.record.content {
            case .note(let note):
                let start = rows.count
                for section in note.blocks {
                    add(section.citations + section.premises.map(\.current), at: section.id,
                        title: item.title + " · " + section.role.rawValue, origin: note.originGoal)
                }
                if rows.count == start { add(note.sources, origin: note.originGoal) }
            case .conversation(let chat):
                for turn in chat.turns {
                    add([turn.passage].compactMap { $0 } + (turn.companions ?? []), at: turn.id, title: turn.question)
                }
            case .annotation(let mark): add([mark.passage])
            case .exercise(let work): if let link = work.source { add([link]) }
            case .project(let project): if let link = project.basis { add([link]) }
            case .goal(let goal):
                add(goal.path.flatMap { [$0.source].compactMap { $0 } + ($0.companions ?? []) })
            default: break
            }
        }
        return rows
    }
}

extension Goal {
    var summaryWithPath: String {
        let overview = [objective, notation, decisions, progress, questions, guidance].compactMap(\.nonempty)
        let steps = path.enumerated().map { index, step in
            let heading = "\(index + 1). \(step.title) · \(step.stage.rawValue) · \(step.author) · \(step.id)"
            let readings = ([step.source].compactMap { $0 } + (step.companions ?? [])).map {
                "\($0.sourceTitle ?? $0.record.uuidString) \($0.locator) @ \($0.revision)"
            }
            return ([heading] + [step.reason].compactMap(\.nonempty) + readings).joined(separator: "\n")
        }
        return (overview + steps).joined(separator: "\n\n")
    }
}

