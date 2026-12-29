import Foundation

enum MarginFilter: String, CaseIterable {
    case active, questions, ideas, answered, repeated, earlier, settled, all

    func accepts(_ mark: Annotation, copies: Int, historical: Bool) -> Bool {
        switch self {
        case .active: mark.settled != true
        case .questions: mark.settled != true && !mark.question.isEmpty && mark.answer.isEmpty
        case .ideas: mark.settled != true && !mark.idea.isEmpty
        case .answered: !mark.answer.isEmpty
        case .repeated: copies > 1
        case .earlier: historical
        case .settled: mark.settled == true
        case .all: true
        }
    }
}

extension LibraryState {
    struct Margin: Encodable, Identifiable {
        var id: UUID { entry.id }
        let entry: RecordSummary
        let historical: Bool
        let available: Bool
        let copies: Int
    }

    func margins(for target: UUID?, goal: UUID? = nil, filter: MarginFilter, query: String = "") -> [Margin] {
        struct Match: Hashable {
            let link: Reference
            let idea, question, answer: String
            let goals: Set<UUID>
        }
        let rows = records(.annotation, goal: goal).compactMap { item -> (Saved, Annotation, Match)? in
            guard let mark = item.record.content.annotation, target == nil || target == mark.passage.record else { return nil }
            let key = Match(link: mark.passage, idea: mark.idea, question: mark.question,
                            answer: mark.answer, goals: Set(item.record.goals))
            return (item, mark, key)
        }
        let counts = Dictionary(grouping: rows, by: { $0.2 }).mapValues(\.count)
        return rows.compactMap { item, mark, key in
            let prior = current[mark.passage.record]?.revision != mark.passage.revision
            let count = counts[key] ?? 1
            guard filter.accepts(mark, copies: count, historical: prior) else { return nil }
            if let text = query.nonempty {
                let terms = [item.title, mark.passage.quote, mark.idea, mark.question, mark.answer, caption(mark.passage)]
                guard terms.contains(where: { $0.localizedCaseInsensitiveContains(text) }) else { return nil }
            }
            return Margin(entry: RecordSummary(item, full: true), historical: prior, available: available(mark.passage), copies: count)
        }
    }
}

extension Record {
    mutating func settle(_ settled: Bool) throws {
        guard case .annotation(var mark) = content else { throw Problem.message("Select an annotation.") }
        mark.settled = settled
        content = .annotation(mark)
    }
}
