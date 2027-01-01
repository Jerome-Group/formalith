import Foundation

/// Reading paths point to a source without changing its revision. Include the
/// reverse link for browsing only. Access decisions still use explicit membership.
struct ReadingAssignments {
    private var assignments = [UUID: Set<UUID>]()

    init(_ state: LibraryState) {
        for item in state.current.values where !item.record.archived {
            guard let goal = item.record.content.goal else { continue }
            for source in goal.readingIDs { assignments[source, default: []].insert(item.id) }
        }
    }

    func goals(of item: Saved) -> Set<UUID> {
        let direct = Set(item.record.goals)
        guard item.kind == .source else { return direct }
        return direct.union(assignments[item.id] ?? [])
    }

    func includes(_ item: Saved, under goal: UUID?) -> Bool {
        guard let goal, item.kind == .source else { return item.record.belongs(to: goal) }
        return item.record.goals.contains(goal) || assignments[item.id]?.contains(goal) == true
    }
}

struct WorkspaceOverview {
    enum Category: String, CaseIterable {
        case goal = "Goals", source = "Sources", note = "Notes"
        case exercise = "Exercises", conversation = "Chats", project = "Projects"

        init?(_ kind: Kind) {
            switch kind {
            case .goal: self = .goal
            case .source: self = .source
            case .note: self = .note
            case .exercise: self = .exercise
            case .conversation: self = .conversation
            case .manuscript, .python, .sage, .notebook, .lean: self = .project
            default: return nil
            }
        }

        func summary(_ count: Int) -> String {
            count.formatted() + " " + (count == 1 ? String(rawValue.dropLast()) : rawValue).lowercased()
        }
    }

    struct Shelf: Identifiable {
        let subject: Saved
        let depth: Int
        let items: [Saved]
        let subfields: Int
        var id: UUID { subject.id }

        var shortSummary: String {
            if subfields > 0 {
                let count = items.count
                let children = subfields == 1 ? "1 subfield" : "\(subfields) subfields"
                if count == 0 { return children }
                return children + (count == 1 ? " · 1 item in total" : " · \(count) items in total")
            }
            var counts = [Category: Int]()
            for item in items {
                if let category = Category(item.kind) { counts[category, default: 0] += 1 }
            }
            let visible = Category.allCases.filter { counts[$0] != nil }.prefix(2)
            var labels = visible.map { $0.summary(counts[$0, default: 0]) }
            let more = items.count - visible.reduce(0) { $0 + counts[$1, default: 0] }
            if more > 0 { labels.append(more == 1 ? "1 other item" : "\(more) other items") }
            return labels.joined(separator: " · ")
        }

        var contents: [(kind: Category, rows: [Saved])] {
            let groups = Dictionary(grouping: items) { Category($0.kind) }
            return Category.allCases.compactMap { kind in groups[kind].map { (kind, $0) } }
        }
    }

    struct Suggestion: Identifiable {
        let item: Saved
        let target: Reference
        let title: String
        let action: String
        let symbol: String
        var id: Reference { target }

        init(_ item: Saved, _ action: String, _ symbol: String, step: Milestone? = nil) {
            self.item = item
            target = item.reference(block: step?.id)
            title = step?.title ?? item.title
            self.action = action
            self.symbol = symbol
        }
    }

    let readings: ReadingAssignments
    let subjects: [Shelf]
    let unfiled: [Saved]
    let goals: [Saved]
    let recent: [Saved]
    let materials: [Saved]
    let courses: [UUID: CourseGuide]
    private let queue: [Suggestion]
    private let searchable: [Saved]

    init(_ state: LibraryState) {
        let active = state.active
        readings = ReadingAssignments(state)
        let fields = active.filter { $0.kind == .subject }.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
        }
        let fieldIDs = Set(fields.map(\.id))
        let children = Dictionary(grouping: fields) { subject in
            subject.record.content.subject?.parent.flatMap { fieldIDs.contains($0) ? $0 : nil }
        }
        let work = active.filter { Category($0.kind) != nil }
        materials = work.filter { $0.kind != .goal }
        searchable = active.filter { $0.kind != .proposal && $0.kind != .relation }
        let ready = work.filter { state.conflicts[$0.id] == nil && state.waiting[$0.id] == nil }
        goals = ready.filter { $0.kind == .goal }
        let guides = goals.compactMap { goal in CourseGuide(goal, in: state).map { (goal.id, $0) } }
        courses = Dictionary(uniqueKeysWithValues: guides)
        var sequence: [UUID: Int] = [:]
        for (_, guide) in guides {
            let start = guide.rows.firstIndex(where: \.isCurrent) ?? 0
            for row in guide.rows.dropFirst(start) + guide.rows.prefix(start) {
                for item in row.exercises where sequence[item.id] == nil { sequence[item.id] = sequence.count }
            }
        }
        recent = Array(ready.lazy.filter {
            if let chat = $0.record.content.conversation { return !chat.turns.isEmpty }
            if let exercise = $0.record.content.exercise, sequence[$0.id] != nil {
                return !exercise.attempts.isEmpty || exercise.draft != nil
            }
            return $0.kind != .goal
        }.prefix(4))
        var attempts = [Suggestion](), unclear = [Suggestion](), drafts = [Suggestion](), practice = [Suggestion]()
        for item in ready {
            switch item.record.content {
            case .exercise(let exercise) where exercise.open && exercise.prompt.nonempty != nil:
                if exercise.draft?.work.nonempty != nil {
                    attempts.append(Suggestion(item, "Finish an attempt", "pencil.line"))
                } else if exercise.attempts.isEmpty {
                    practice.append(Suggestion(item, "Try an exercise", "questionmark.diamond"))
                }
            case .goal(let goal):
                if let step = goal.path.first(where: { $0.stage == .revisit }) {
                    unclear.append(Suggestion(item, "Revisit an unclear step", "arrow.uturn.backward.circle", step: step))
                }
            case .note(let note) where note.draft:
                drafts.append(Suggestion(item, "Review a draft", "doc.text.magnifyingglass"))
            default: break
            }
        }
        if !sequence.isEmpty {
            practice.sort { sequence[$0.item.id, default: .max] < sequence[$1.item.id, default: .max] }
        }
        queue = attempts + unclear + drafts + practice
        var rows = [UUID: [Saved]]()
        var outside = [Saved]()
        var ancestors = [UUID: [UUID]]()
        func parents(of id: UUID) -> [UUID] {
            if let known = ancestors[id] { return known }
            let chain = state.ancestry(id).prefix { state.current[$0]?.record.archived == false }
            ancestors[id] = Array(chain)
            return Array(chain)
        }
        for item in work {
            let goals = item.kind == .goal ? [item.id] : readings.goals(of: item)
            let inherited = goals.flatMap(parents).flatMap { state.current[$0]?.record.subjects ?? [] }
            let ids = Set((item.record.subjects + inherited).flatMap(parents)).intersection(fieldIDs)
            if ids.isEmpty { outside.append(item) }
            for id in ids { rows[id, default: []].append(item) }
        }
        unfiled = outside
        var ordered = [Shelf]()
        var visited = Set<UUID>()
        func walk(_ root: Saved) {
            var pending = [(root, 0)]
            while let (field, depth) = pending.popLast() {
                guard visited.insert(field.id).inserted else { continue }
                ordered.append(Shelf(subject: field, depth: depth, items: rows[field.id] ?? [],
                                     subfields: children[field.id]?.count ?? 0))
                for child in (children[field.id] ?? []).reversed() { pending.append((child, depth + 1)) }
            }
        }
        for root in children[nil] ?? [] { walk(root) }
        for field in fields where !visited.contains(field.id) { walk(field) }
        subjects = ordered
    }

    func featuredGoal(choice: UUID? = nil, lastOpened: UUID? = nil) -> Saved? {
        if let choice, let chosen = goals.first(where: { $0.id == choice }) { return chosen }
        if let lastOpened, let item = searchable.first(where: { $0.id == lastOpened }),
           let previous = goals.first(where: { readings.includes(item, under: $0.id) }),
           previous.record.content.goal?.resumeStep != nil { return previous }
        if let active = goals.compactMap({ item in
            courses[item.id]?.current?.chat.map { (item, $0.date) }
        }).max(by: { $0.1 < $1.1 }) { return active.0 }
        for stage in [Milestone.Stage.reading, .revisit, .next] {
            if let match = goals.first(where: { $0.record.content.goal?.resumeStep?.stage == stage }) { return match }
        }
        return goals.first
    }

    func suggestions(for goal: UUID?, limit: Int = 3) -> [Suggestion] {
        guard limit > 0 else { return [] }
        var seen = Set<String>(), actions = [Suggestion]()
        for suggestion in queue {
            if let goal, suggestion.item.id != goal, !suggestion.item.record.goals.contains(goal) { continue }
            if seen.insert(suggestion.action).inserted { actions.append(suggestion) }
            if actions.count == limit { break }
        }
        return actions
    }

    struct Companion: Identifiable {
        let item: Saved
        let target: Reference
        let role: String
        var id: UUID { item.id }
        var courseAction: String {
            switch item.kind {
            case .source: "Open reading"
            case .note: "Study notes"
            case .conversation: "Chat history"
            default: item.record.displayTitle
            }
        }
    }

    func companions(of item: Saved, in state: LibraryState) -> [Companion] {
        guard let goal = item.record.content.goal else { return [] }
        let materials = self.materials.lazy.filter { $0.record.goals.contains(item.id) }
        let reading: Reference?
        let study: Saved?
        let chat: Saved?
        if goal.kind == .course, !goal.path.isEmpty {
            guard let row = courses[item.id]?.current else { return [] }
            reading = row.step.source
            study = row.note
            chat = row.chat
        } else {
            reading = goal.resumeStep?.source ?? goal.primarySource.flatMap { state.current[$0]?.ref }
            study = goal.study.flatMap { state.current[$0] } ?? materials.first { $0.kind == .note }
            chat = materials.first { $0.record.content.conversation?.turns.isEmpty == false }
        }
        var seen = Set<UUID>()
        let links: [(String, Reference?)] = [("Reading", reading), ("Note", study?.ref), ("Chat", chat?.ref)]
        return links.compactMap { role, target in
            guard let target, let linked = state.current[target.record], state.available(target), !linked.record.archived,
                  linked.id != item.id, state.conflicts[linked.id] == nil, state.waiting[linked.id] == nil,
                  seen.insert(linked.id).inserted else { return nil }
            return Companion(item: linked, target: target, role: role)
        }
    }

    func matches(_ query: String, limit: Int = 8) -> [Saved] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty, limit > 0 else { return [] }
        var titles = [Saved](), tags = [Saved]()
        for item in searchable {
            if terms.allSatisfy(item.title.localizedStandardContains) { titles.append(item) }
            else if tags.count < limit {
                let text = ([item.record.displayTitle] + item.record.tags).joined(separator: " ")
                if terms.allSatisfy(text.localizedStandardContains) { tags.append(item) }
            }
            if titles.count == limit { break }
        }
        return Array((titles + tags).prefix(limit))
    }
}

enum Filing: String, CaseIterable {
    case goal = "Goal", subject = "Subject", kind = "Type", list = "None"

    struct Group: Identifiable {
        let id: String
        let name: String
        var rows: [Saved] = []
    }

    func groups(_ entries: [Saved], in state: LibraryState, goal: UUID? = nil, subject: UUID? = nil,
                readings cached: ReadingAssignments? = nil) -> [Group] {
        let readings = cached ?? ReadingAssignments(state)
        var grouped = [String: Group]()
        var paths = [UUID: [UUID]]()
        func path(_ id: UUID) -> [UUID] {
            if let result = paths[id] { return result }
            let result = Array(state.ancestry(id).prefix { state.current[$0]?.record.archived == false })
            paths[id] = result
            return result
        }
        func add(_ item: Saved, to key: String, named title: @autoclosure () -> String) {
            grouped[key, default: Group(id: key, name: title())].rows.append(item)
        }
        for item in entries {
            switch self {
            case .list:
                add(item, to: "", named: "")
            case .kind:
                let label = item.record.content.note?.type.rawValue ?? item.record.content.source?.type.rawValue ?? item.kind.label
                add(item, to: item.kind.rawValue + "/" + label, named: label)
            case .goal:
                let ids = readings.goals(of: item).filter { id in
                    (goal == nil || goal == id) && state.current[id]?.kind == .goal && !path(id).isEmpty
                }
                if ids.isEmpty { add(item, to: "", named: "Independent work") }
                for id in ids { add(item, to: id.uuidString, named: state.current[id]?.title ?? "Goal") }
            case .subject:
                let goals = item.kind == .goal ? [item.id] : readings.goals(of: item)
                let inherited = goals.flatMap(path).flatMap { state.current[$0]?.record.subjects ?? [] }
                let ids = Set(item.record.subjects + inherited).filter { id in
                    guard state.current[id]?.kind == .subject, !path(id).isEmpty else { return false }
                    return subject.map { path(id).contains($0) } ?? true
                }
                // A goal filed in a subfield can also name its parent. Show a single row per branch.
                let ancestors = Set(ids.flatMap { path($0).dropFirst() })
                let leaves = ids.subtracting(ancestors)
                if ids.isEmpty { add(item, to: "", named: "No subject") }
                for id in leaves.isEmpty ? ids : leaves {
                    add(item, to: id.uuidString, named: path(id).reversed().compactMap { state.current[$0]?.title }.joined(separator: " › "))
                }
            }
        }
        return grouped.values.sorted {
            if $0.id.isEmpty || $1.id.isEmpty { return !$0.id.isEmpty }
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }
}

struct GoalMaterials {
    let work: [Saved]
    let sources: [Saved]

    init(_ item: Saved, in state: LibraryState) {
        guard let goal = item.record.content.goal else { work = []; sources = []; return }
        let books = goal.readingIDs
        let active = state.active
        sources = active.filter { $0.kind == .source && (books.contains($0.id) || $0.record.goals.contains(item.id)) }
        work = active.filter { candidate in
            (candidate.record.goals.contains(item.id) || candidate.record.content.goal?.parent == item.id)
                && candidate.kind != .source && WorkspaceOverview.Category(candidate.kind) != nil
        }.sorted { $0.record.priority(in: item.id) > $1.record.priority(in: item.id) }
    }
}

extension Goal {
    fileprivate var readingIDs: Set<UUID> {
        var ids = Set([primarySource, syllabus?.record].compactMap { $0 })
        for step in path {
            if let source = step.source { ids.insert(source.record) }
            for ref in step.companions ?? [] { ids.insert(ref.record) }
            for reading in step.assignments ?? [] { ids.insert(reading.start.record) }
        }
        return ids
    }

    var resumeStep: Milestone? {
        for stage in [Milestone.Stage.reading, .revisit, .next] {
            if let step = path.first(where: { $0.stage == stage }) { return step }
        }
        return nil
    }
}

enum StudyLabel {
    private static let prefix = try! NSRegularExpression(
        pattern: #"(?i)^(?:(?:step|part|chapter)\s+\d+[.:\s·—-]+|(?:study|explore|proof|chat|note)\s*[·:—]\s*|(?:please\s+)?(?:can you\s+)?(?:teach me|show me|walk me through|explain|help me understand|help me prove)\s+(?:the proof of\s+)?(?:the\s+)?)+"#)
    private static let result = try! NSRegularExpression(
        pattern: #"(?i)\b(?:lemma|theorem|definition|proposition|corollary|exercise|example|section|thm\.|prop\.)\s+\d+(?:\.\d+)*[a-z]?\b"#)

    static func question(_ prompt: String) -> String {
        let first = String(prompt.prefix(512)).split(separator: #/\?\s*|[.!]\s+|\n/#, maxSplits: 1).first.map(String.init) ?? prompt
        let value = first.replacing(#/^(?i)\s*(?:please )?(?:(?:can|could|would) you |(?:how|why|when) (?:do|can|should|would) (?:I|we) )/#, with: "")
        var phrase = value.replacing(#/^(?i)(?:use|apply|prove|explain|show|define|calculate|derive) (?:a |an |the )?(.+)/#) { String($0.1) }
        if let clause = phrase.firstMatch(of: #/(?i)\s+(?:when|while|without|given that|so that|starting from|in the context of)\s+/#),
           phrase[..<clause.range.lowerBound].count >= 9 {
            phrase = String(phrase[..<clause.range.lowerBound])
        }
        if phrase.contains(#/^(?:change|replace|find|count|compare|compute|check|show|give|choose|move|fix|expand|write)\s/#) {
            phrase = phrase.prefix(1).uppercased() + phrase.dropFirst()
        }
        return make(phrase.nonempty ?? first)
    }

    static func make(_ text: String, limit: Int = 36) -> String {
        let value = MathLabel.plain(String(text.prefix(512))).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var name = prefix.stringByReplacingMatches(in: value, range: NSRange(value.startIndex..., in: value), withTemplate: "")
        if name.isEmpty { name = value }
        if name.count <= limit { return name }
        if let match = result.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
           let range = Range(match.range, in: name), match.range.length <= limit {
            return String(name[range])
        }
        if let divider = name.range(of: " to ", options: [.backwards, .caseInsensitive]),
           name.lowercased().hasPrefix("from ") {
            name = String(name[divider.upperBound...]).replacingOccurrences(of: #"(?i)^the "#, with: "", options: .regularExpression)
        }
        let shorter = name.replacingOccurrences(of: #"(?i)\s+(the|an|a)\s+"#, with: " ", options: .regularExpression)
        if shorter.count <= limit { return shorter }
        let words = name.split(separator: " ")
        var label = ""
        for word in words {
            if label.count + word.count + (label.isEmpty ? 0 : 1) > limit { break }
            label += (label.isEmpty ? "" : " ") + word
        }
        let stop = ["a", "an", "of", "to", "the", "in", "for", "and", "with", "on", "from", "·", "—", "over", "after", "before", "through", "using", "under", "at", "by", "when", "while", "as", "why", "if", "that", "which", "or", "but", "is", "are"]
        while let last = label.split(separator: " ").last, last.count < label.count, stop.contains(last.lowercased()) {
            label.removeLast(last.count + 1)
        }
        return label.isEmpty ? String(name.prefix(limit)) : label
    }
}

extension Record {
    var displayTitle: String {
        if content.conversation?.workspace == true { return "Workspace chat" }
        if let alias = shortTitle?.nonempty { return StudyLabel.make(alias) }
        guard let chat = content.conversation, chat.hasInitialTitle(title), let first = chat.turns.first else {
            return StudyLabel.make(title)
        }
        if let suggestion = chat.turns.last(where: { $0.status == .finished && $0.suggestions?.valid == true })?.suggestions?.title?.nonempty {
            return StudyLabel.make(suggestion)
        }
        return StudyLabel.question(first.question)
    }
}

extension Milestone {
    var displayTitle: String { StudyLabel.make(shortTitle?.nonempty ?? title) }
}
