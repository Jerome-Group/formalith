import Foundation

struct MapGraph {
    struct Node: Identifiable {
        let item: Saved
        let ref: Reference
        let title: String
        let subtitle: String
        let detail: String
        let emphasis: Int
        var connections: [Edge] = []
        var order: Int?
        var id: String { ref.mapKey }
        var warning: Bool { connections.contains(where: \.warning) }
        var displayTitle: String {
            guard isPart else { return item.record.displayTitle }
            if let block = ref.block {
                if let note = item.record.content.note, let index = note.blocks.firstIndex(where: { $0.id == block }) {
                    let section = note.blocks[index]
                    if [.code, .equation].contains(section.role) {
                        let context = note.blocks[..<index].last { $0.role == .heading }?.text
                        return section.role.rawValue + " " + String(index + 1) + (context.map { " · " + StudyLabel.make($0, limit: 22) } ?? "")
                    }
                }
                if let step = item.record.content.goal?.path.first(where: { $0.id == block }) { return step.displayTitle }
                if let turn = item.record.content.conversation?.turns.first(where: { $0.id == block }),
                   turn.suggestions?.valid == true, let alias = turn.suggestions?.title?.nonempty {
                    return StudyLabel.make(alias)
                }
            }
            return StudyLabel.make(title, limit: 34)
        }
        var isPart: Bool { ref.mapKey != item.ref.mapKey }
    }

    struct Edge: Hashable {
        enum Category: Int {
            case premise, concept, exploration, evidence, citation, component, membership
        }
        let start: Reference
        let end: Reference
        let category: Category
        let label: String
        let detail: String
        var tentative = false
        var link: UUID?
        var warning = false
    }

    enum Display: String, CaseIterable { case together = "Both", linked = "Linked", inside = "Inside" }

    func displayed(_ mode: Display) -> [Node] {
        let inside = nodes.filter(\.isPart)
        let links = nodes.filter { !$0.isPart }
        switch mode {
        case .inside: return inside
        case .linked: return links
        case .together:
            if inside.isEmpty || links.isEmpty { return nodes }
            var result = [Node]()
            for i in 0..<max(links.count, inside.count) {
                if i < links.count { result.append(links[i]) }
                if i < inside.count { result.append(inside[i]) }
            }
            return result
        }
    }

    let center: Node?
    let ancestors: [Saved]
    let goal: UUID?
    let nodes: [Node]
    let missing: [Edge]

    init(state: LibraryState, root: UUID?, anchor: Reference? = nil, goal selected: UUID? = nil,
         query: String = "", tentative: Bool = true, all: Bool = false) {
        let owner = root.flatMap { state.current[$0] }
        let goal = owner?.kind == .goal ? root : (owner?.kind == .subject ? nil : selected ?? owner?.record.goals.first)
        self.goal = goal
        let focus = owner.flatMap { item in
            anchor.flatMap { item.contains($0) ? $0 : nil } ?? item.ref
        }
        center = owner.flatMap { item in focus.map { item.mapNode($0, goal: goal) } }
        ancestors = state.lineage(of: owner, goal: goal, part: center?.isPart == true)
        let records = state.active.filter { ![.relation, .proposal].contains($0.kind) }
        let filter = query.trimmed
        var candidates: [String: Node] = [:]
        var unavailable = [Edge]()
        if let focus {
            let pending = Set(state.reviewSteps.map(\.id))
            var seen = Set<Edge>()
            func collect(_ edge: Edge) {
                guard tentative || !edge.tentative else { return }
                let other: Reference
                if focus.includes(edge.start) { other = edge.end }
                else if focus.includes(edge.end) { other = edge.start }
                else { return }
                let inside = other.record == focus.record
                if inside && other.mapKey == focus.mapKey { return }
                var edge = edge
                edge.warning = edge.warning || !state.isExact(edge.start) || !state.isExact(edge.end)
                guard seen.insert(edge).inserted else { return }
                guard let item = state.current[other.record], !item.record.archived, ![.relation, .proposal].contains(item.kind),
                      !inside || item.contains(other) else {
                    unavailable.append(edge)
                    return
                }
                let location = inside ? other : item.ref
                let key = location.mapKey
                if candidates[key] == nil { candidates[key] = item.mapNode(location, goal: goal) }
                candidates[key]?.connections.append(edge)
            }
            for item in state.active where item.kind != .proposal {
                item.projectConnections(in: state, parts: item.id == root, pending: pending, collect)
            }
        } else if root == nil {
            for item in records {
                let parents = item.mapParents
                if !all, filter.isEmpty, parents.contains(where: { state.current[$0]?.record.archived == false }) { continue }
                candidates[item.ref.mapKey] = item.mapNode(item.ref, goal: nil)
            }
        }
        missing = unavailable
        nodes = candidates.values.filter { node in
            filter.isEmpty || ([node.title, node.displayTitle, node.subtitle, node.detail] + node.item.record.tags +
                node.connections.map(\.label)).contains(where: { $0.localizedCaseInsensitiveContains(filter) })
        }.map { node in
            var result = node
            result.connections.sort { $0.category.rawValue < $1.category.rawValue }
            return result
        }.sorted(by: Self.precedes)
    }

    private static func precedes(_ lhs: Node, _ rhs: Node) -> Bool {
        if lhs.order != rhs.order { return (lhs.order ?? .max) < (rhs.order ?? .max) }
        let evidence = { (node: Node) in node.connections.contains { $0.category.rawValue < Edge.Category.component.rawValue } }
        if evidence(lhs) != evidence(rhs) { return evidence(lhs) }
        let a = lhs.item.kind, b = rhs.item.kind
        let first: [Kind] = [.subject, .goal]
        if first.firstIndex(of: a) != first.firstIndex(of: b) {
            return (first.firstIndex(of: a) ?? .max) < (first.firstIndex(of: b) ?? .max)
        }
        if lhs.emphasis != rhs.emphasis { return lhs.emphasis > rhs.emphasis }
        if lhs.warning != rhs.warning { return lhs.warning }
        if lhs.title != rhs.title { return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending }
        return lhs.id < rhs.id
    }
}

extension Reference {
    var mapKey: String {
        var key = record.uuidString
        if let block { key += "/b/" + block.uuidString }
        if let unit { key += "/u/" + unit.uuidString }
        else if let page { key += "/p/" + String(page) }
        if let file { key += "/f/" + String(line ?? 0) + "/" + file }
        return key
    }

    fileprivate func includes(_ other: Reference) -> Bool {
        guard record == other.record else { return false }
        if block == nil && unit == nil && page == nil && file == nil { return true }
        guard revision == other.revision else { return false }
        if let file, self.line == nil { return file == other.file }
        if let page, unit == nil { return page == other.page }
        return mapKey == other.mapKey
    }
}

extension LibraryState {
    fileprivate func isExact(_ ref: Reference) -> Bool { current[ref.record]?.contains(ref) == true }

    func lineage(of item: Saved?, goal: UUID?, part: Bool) -> [Saved] {
        guard let item else { return [] }
        let home = goal.flatMap { item.record.belongs(to: $0) ? $0 : nil } ?? item.record.goals.first
        let goals = (item.kind == .goal ? ancestry(item.id) : home.map(ancestry) ?? []).reversed()
        let subject = item.kind == .subject ? item.id :
            goals.lazy.compactMap { current[$0]?.record.subjects.first }.first ?? item.record.subjects.first
        let subjects = subject.map(ancestry) ?? []
        var seen = Set<UUID>()
        return (Array(subjects.reversed()) + goals + (part ? [item.id] : [])).compactMap { id in
            guard (part || id != item.id), seen.insert(id).inserted, let parent = current[id], !parent.record.archived else { return nil }
            return parent
        }
    }
}

private extension Saved {
    var mapParents: [UUID] {
        let value = record.content
        return record.goals + record.subjects + [value.subject?.parent, value.goal?.parent].compactMap { $0 }
    }

    func mapNode(_ ref: Reference, goal: UUID?) -> MapGraph.Node {
        let value = record.content
        var name = title
        var kind = self.kind.label
        var order: Int?
        var detail = ""
        if let key = ref.block {
            if let blocks = value.note?.blocks, let i = blocks.firstIndex(where: { $0.id == key }) {
                order = i
                kind = blocks[i].role.rawValue + " · §\(i + 1)"
                name = blocks[i].text.nonempty ?? kind
            } else if let turns = value.conversation?.turns, let i = turns.firstIndex(where: { $0.id == key }) {
                order = i
                kind = "Turn \(i + 1) · " + turns[i].mode.rawValue
                name = turns[i].question
            } else if let steps = value.goal?.path, let i = steps.firstIndex(where: { $0.id == key }) {
                order = i
                name = steps[i].title
                kind = "Step \(i + 1) · " + steps[i].stage.rawValue
                detail = steps[i].reason
            } else if let attempts = value.exercise?.attempts, let i = attempts.firstIndex(where: { $0.id == key }) {
                order = i
                name = "Attempt \(i + 1)"
                kind = (attempts[i].support ?? .unspecified).label
                detail = attempts[i].work
            }
        } else if let key = ref.unit, let units = value.source?.units, let i = units.firstIndex(where: { $0.id == key }) {
            order = i
            name = units[i].title
            kind = ref.locator
        } else if let file = ref.file {
            order = file == value.project?.root ? 0 : 1
            kind = ref.line.map { "Declaration · line \($0)" } ?? "File"
            name = ref.line == nil ? file : value.project?.declaration.nonempty ?? file
            detail = file
        } else if let page = ref.page {
            order = page
            name = ref.locator
            detail = ref.quote
        } else {
            switch value {
            case .goal(let home): detail = home.objective
            case .subject(let area):
                kind = area.parent == nil ? "Subject" : "Subfield"
                detail = area.overview
            case .note(let note):
                kind = note.type.rawValue
                detail = note.blocks.first?.text ?? ""
            case .conversation(let chat): detail = chat.turns.last?.question ?? chat.origin?.quote ?? ""
            case .source(let source): detail = source.citation.nonempty ?? source.abstract
            case .project(let project): detail = project.declaration.nonempty ?? project.root
            case .result(let run): detail = run.action + " · " + run.state.rawValue
            case .annotation(let mark): detail = mark.question.nonempty ?? mark.idea
            case .exercise(let exercise): detail = exercise.prompt
            default: break
            }
        }
        var label = name.split(whereSeparator: \.isNewline).first.map(String.init) ?? title
        if let formula = label.firstIndex(of: "$") {
            let words = String(label[..<formula]).trimmed
            if detail.isEmpty { detail = name }
            label = words.count < 10 ? kind : words + "…"
        }
        if detail.isEmpty && name != title { detail = title }
        return .init(item: self, ref: ref, title: label.clipped(112), subtitle: kind, detail: detail.clipped(340),
                     emphasis: record.priority(in: goal), order: order)
    }

    func projectConnections(in state: LibraryState, parts: Bool, pending: Set<ReviewStep.ID>, _ append: (MapGraph.Edge) -> Void) {
        typealias Edge = MapGraph.Edge
        let home = ref
        func connect(_ to: Reference?, _ type: Edge.Category, _ label: String, _ detail: String = "", from: Reference? = nil) {
            guard let to else { return }
            append(Edge(start: from ?? home, end: to, category: type, label: label, detail: detail.clipped(360)))
        }
        func member(_ id: UUID?, _ label: String) {
            connect(id.flatMap { state.current[$0]?.ref }, .membership, label)
        }
        func part(_ child: Reference, _ name: String) {
            if parts { connect(child, .component, name) }
        }
        func inline(_ links: [InlineLink]?, from: Reference, skipping known: [Reference]) {
            for link in links ?? [] {
                if let target = link.resolved, !known.contains(target) {
                    connect(target, .citation, "Cites", link.label, from: from)
                }
            }
        }
        if let relation = record.content.relation {
            if parts {
                for (label, endpoint) in [("From", relation.from), ("To", relation.to)] {
                    append(Edge(start: home, end: endpoint, category: .concept, label: label,
                                detail: relation.reason, tentative: relation.tentative, link: id))
                }
            }
            append(Edge(start: relation.from, end: relation.to, category: .concept, label: relation.kind.rawValue,
                        detail: relation.reason, tentative: relation.tentative, link: id))
            return
        }
        for goal in record.goals { member(goal, "In goal") }
        for area in record.subjects { member(area, "In subject") }
        switch record.content {
        case .subject(let subject): member(subject.parent, "Subfield of")
        case .goal(let goal):
            member(goal.parent, "Part of")
            member(goal.primarySource, "Follows")
            member(goal.study, "Study notes")
            connect(goal.syllabus, .citation, "Syllabus", goal.syllabusUse ?? "")
            for step in goal.path {
                let point = reference(block: step.id)
                part(point, "Plan")
                connect(step.source, .citation, "Reads", step.title, from: point)
                for ref in step.companions ?? [] { connect(ref, .citation, "Alongside", step.title, from: point) }
            }
        case .source(let source):
            if parts {
                for unit in source.units { part(reference(page: unit.first, unit: unit.id), "Section") }
            }
        case .note(let note):
            var cited = Set<Reference>()
            for block in note.blocks {
                let point = reference(block: block.id)
                part(point, block.role.rawValue)
                for use in block.premises {
                    let check = ReviewStep.ID(note: id, block: block.id, use: use.id)
                    append(Edge(start: point, end: use.current, category: .premise, label: "Uses premise",
                                detail: use.reason, warning: pending.contains(check)))
                }
                for ref in block.citations { connect(ref, .citation, "Cites", ref.quote, from: point) }
                inline(block.inlineLinks, from: point, skipping: block.citations)
                cited.formUnion(block.citations)
            }
            for ref in note.sources where !cited.contains(ref) { connect(ref, .citation, "Study source", ref.quote) }
        case .conversation(let chat):
            connect(chat.origin, .exploration, "Explores", chat.origin?.quote ?? "")
            member(chat.study, "Study notes")
            for turn in chat.turns {
                let point = reference(block: turn.id)
                part(point, "Turn")
                connect(turn.passage, .exploration, "Asks about", turn.question, from: point)
                connect(turn.annotation, .exploration, "Annotates", turn.question, from: point)
                inline(turn.inlineLinks, from: point, skipping: [turn.passage].compactMap { $0 })
                for change in turn.changes ?? [] {
                    let destination = change.destination(in: state)
                    if change.kind != .proposal || destination.ref.record != change.saved.record {
                        connect(destination.ref, .evidence, destination.action, change.reason, from: point)
                    }
                }
            }
        case .annotation(let mark):
            connect(mark.passage, .exploration, "Annotates", mark.question.nonempty ?? mark.idea)
            connect(mark.reply, .exploration, "Replies to")
            if let id = mark.conversation, let item = state.current[id] {
                connect(item.reference(block: mark.turn), .exploration, "Discussed in")
            }
        case .exercise(let exercise):
            connect(exercise.source, .citation, "From")
            for attempt in exercise.attempts {
                let point = reference(block: attempt.id)
                part(point, "Attempt")
                connect(attempt.source, .citation, "From", from: point)
            }
        case .project(let project):
            connect(project.basis, .evidence, "Based on")
            for ref in project.paperReadings ?? [] { connect(ref, .citation, "Cites") }
            for cite in project.citations { connect(cite.current, .citation, "Cites", cite.key) }
            if parts {
                for file in project.files.keys.sorted() { part(reference(file: file), "File") }
                for location in declarationTargets { part(location, "Declaration") }
            }
        case .result(let run): connect(run.input, .evidence, run.action, run.state.rawValue)
        default: break
        }
    }
}

extension Saved {
    var declarationTargets: [Reference] {
        guard let project = record.content.project, let name = project.declaration.nonempty else { return [] }
        var found: [Reference] = []
        for file in project.files.keys.sorted() where file.hasSuffix(".lean") {
            guard let body = project.files[file]?.text else { continue }
            for (index, line) in body.components(separatedBy: "\n").enumerated() {
                guard let match = line.firstMatch(of: #/^\s*(?:(?:private|protected|noncomputable)\s+)*(?:theorem|lemma|def|abbrev|example)\s+([^\s:({\[]+)/#),
                      match.1 == name else { continue }
                found.append(reference(file: file, line: index + 1))
            }
        }
        return found
    }
}

extension MapGraph.Edge {
    var explanation: String {
        [tentative ? "Tentative" : nil, label, detail.nonempty, warning ? "Check revision" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
}
