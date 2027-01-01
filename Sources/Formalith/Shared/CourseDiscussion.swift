import CryptoKit
import Foundation

extension UUID {
    func derived(_ name: String) -> UUID {
        let bytes = SHA256.hash(data: Data("\(name)/\(self)".utf8))
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}

struct CourseDiscussion {
    let step: Milestone
    let existing: Saved?
    let record: Record

    init(goal: UUID, step id: UUID, in state: LibraryState) throws {
        try self.init(goal: goal, step: id, in: state, candidates: nil)
    }

    /// Use the same edition and step matching as the course outline. Never guess from a title.
    static func practice(_ exercise: Saved, goal: UUID?, in state: LibraryState) throws -> CourseDiscussion? {
        guard let goal, let course = state.current[goal], course.record.content.goal?.kind == .course,
              exercise.kind == .exercise, exercise.record.goals.contains(goal) else { return nil }
        guard let guide = CourseGuide(course, in: state), state.current[exercise.id]?.revision == exercise.revision,
              state.conflicts[exercise.id] == nil, state.waiting[exercise.id] == nil else {
            throw Problem.message("Reopen the current course and exercise before asking.")
        }
        let matches = guide.rows.filter { $0.exercises.contains(where: { $0.id == exercise.id }) }
        guard matches.count == 1, let row = matches.first else { return nil }
        return try Self(goal: goal, step: row.id, in: state)
    }

    static func chats(for item: Saved, in state: LibraryState) -> [UUID: Saved] {
        guard let course = item.record.content.goal, course.kind == .course else { return [:] }
        var candidates: [UUID: [Saved]] = [:]
        for entry in state.current.values {
            guard let origin = entry.record.content.conversation?.origin,
                  origin.record == item.id, let step = origin.block else { continue }
            candidates[step, default: []].append(entry)
        }
        var chats: [UUID: Saved] = [:]
        for step in course.path {
            chats[step.id] = try? Self(goal: item.id, step: step.id, in: state,
                                       candidates: candidates[step.id] ?? []).existing
        }
        return chats
    }

    private init(goal: UUID, step id: UUID, in state: LibraryState, candidates: [Saved]?) throws {
        guard let item = state.current[goal], !item.record.archived,
              let course = item.record.content.goal, course.kind == .course,
              let step = course.path.first(where: { $0.id == id }) else {
            throw Problem.message("Choose a current step in this course.")
        }
        func check(_ key: UUID) throws {
            guard state.conflicts[key] == nil, state.waiting[key] == nil else {
                throw Problem.message("Resolve the pending course or chat changes before continuing.")
            }
        }
        try check(goal)
        self.step = step
        var key = goal.derived("course-chat/\(id)")
        func matches(_ entry: Saved) -> Bool {
            guard !entry.record.archived, entry.record.goals.contains(goal),
                  let chat = entry.record.content.conversation, chat.workspace != true,
                  let anchor = chat.origin else { return false }
            return anchor.record == goal && anchor.block == id
        }
        // A rename, reorder or progress update changes the goal revision but keeps the step's identity.
        while let occupied = state.current[key], !matches(occupied) {
            try check(key)
            key = key.derived("replacement")
        }
        try check(key)
        if let chat = state.current[key] ?? (candidates?.filter(matches) ?? state.current.values.filter(matches)).max(by: {
            $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date < $1.date
        }) {
            try check(chat.id)
            existing = chat
            record = chat.record
        } else {
            existing = nil
            let origin = item.reference(block: id)
            let chat = Dialogue(origin: origin, mode: .teach, separateStudy: course.study == nil ? true : nil)
            record = Record(id: key, title: step.title, shortTitle: step.shortTitle,
                            content: .conversation(chat),
                            goals: [goal], subjects: item.record.subjects)
        }
    }

    var reading: ChatReading {
        guard let previous = existing?.record.content.conversation?.turns.last(where: {
            $0.status == .finished && $0.passage?.page != nil
        }) else { return ChatReading(passage: step.source) }
        let reading = previous.chatReading
        // A page range is a single reading. Independent references belong to the original question.
        if previous.isSavedQuestion || reading.range != nil { return reading }
        return ChatReading(passage: previous.passage, excerpt: previous.submittedExcerpt)
    }

    var passage: Reference? { reading.passage }

    var opening: String {
        "Teach me \(step.title) in the order of the reading. Start with the idea behind the first part and show the working."
    }

    var buttonTitle: String { existing == nil ? "Start chat" : "Resume chat" }
}

extension Saved {
    func resumeStep(in state: LibraryState) -> Milestone? {
        guard let goal = record.content.goal else { return nil }
        guard goal.kind == .course else { return goal.resumeStep }
        let pending = goal.path.filter { $0.stage != .done && $0.stage != .discussed }
        let steps = Set(pending.map(\.id))
        let last = state.current.values.lazy.filter { item in
            guard !item.record.archived, item.record.goals.contains(id),
                  state.conflicts[item.id] == nil, state.waiting[item.id] == nil,
                  let chat = item.record.content.conversation, chat.workspace != true,
                  let origin = chat.origin, origin.record == id, let step = origin.block else { return false }
            return steps.contains(step)
        }.max { a, b in
            a.date == b.date ? a.id.uuidString < b.id.uuidString : a.date < b.date
        }
        let key = last?.record.content.conversation?.origin?.block
        return pending.first { $0.id == key } ?? goal.resumeStep
    }
}
