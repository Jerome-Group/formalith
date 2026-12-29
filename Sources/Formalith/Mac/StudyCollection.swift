import Foundation

struct StudyCollection {
    static let limit = 60
    let record: Record
    let target: Reference?
    let entries: Int
    let skipped: Int

    init(items: [Saved], title: String, goal: UUID?, appendingTo prior: Saved? = nil, id: UUID = UUID()) throws {
        guard (1...24).contains(items.count), Set(items.map(\.id)).count == items.count,
              prior == nil || prior?.record.content.note != nil, prior != nil || title.nonempty != nil else {
            throw Problem.message("Choose one to 24 distinct records and a note or a new title.")
        }
        var note = prior?.record.content.note ?? Note(originGoal: goal, blocks: [], draft: true)
        var count = 0, omitted = 0, size = 0
        for item in items {
            guard !item.record.archived, item.id != prior?.id else { throw Problem.message("Choose active records distinct from the destination.") }
            let before = note.blocks.count
            switch item.record.content {
            case .conversation(let chat):
                for turn in chat.turns {
                    guard turn.status == .finished, turn.answer.nonempty != nil,
                          !note.blocks.contains(where: { $0.id == turn.id || $0.id == turn.id.derived("question") }) else {
                        omitted += 1
                        continue
                    }
                    count += 1
                    guard count <= Self.limit else { throw Problem.message("Choose at most 60 new entries per batch.") }
                    note.retain(turn, in: item)
                }
            case .annotation(let mark):
                let key = item.id.derived("annotation/" + item.revision)
                if note.blocks.contains(where: { $0.id == key }) { omitted += 1; continue }
                let refs = [mark.passage, item.ref]
                let heading = mark.question.nonempty ?? item.title
                note.blocks.append(Block(id: key, role: .heading, text: heading, citations: refs))
                if let text = mark.idea.nonempty {
                    note.blocks.append(Block(id: key.derived("idea"), role: .observation, text: text, citations: refs))
                }
                if let text = mark.answer.nonempty {
                    note.blocks.append(Block(id: key.derived("answer"), role: .observation, text: text, citations: refs, author: "Agent"))
                }
                if !note.sources.contains(mark.passage) { note.sources.append(mark.passage) }
                count += 1
            case .result(let run):
                let key = item.id.derived("result/" + item.revision)
                if run.state == .incomplete || note.blocks.contains(where: { $0.id == key }) { omitted += 1; continue }
                let refs = [item.ref, run.input].compactMap { $0 }
                let heading = "\(run.action) · \(run.state.rawValue) · \(item.title)"
                let status = run.comparison.map { "\($0.condition) · observed \($0.observed) · matched \($0.matched)" }
                let report = [status, run.output.nonempty?.clipped(8000), run.diagnostics.nonempty?.clipped(1600),
                              run.environment.nonempty?.clipped(450)].compactMap { $0 }.joined(separator: "\n")
                note.blocks += [
                    Block(id: key, role: .heading, text: heading, citations: refs, author: "Tool"),
                    Block(id: key.derived("report"), role: .code, text: report, citations: refs, author: "Tool")
                ]
                count += 1
            default: throw Problem.message("Collect conversations, annotations or saved runs.")
            }
            size += note.blocks.dropFirst(before).reduce(0) { $0 + $1.text.utf8.count }
            guard count <= Self.limit, size <= 768 * 1024 else {
                throw Problem.message("Choose at most 60 new entries and 768 KiB of text per batch.")
            }
        }
        guard count > 0 else { throw Problem.message("No new completed turns, annotations or runs to collect.") }
        target = prior?.ref
        var value = prior?.record ?? Record(id: id, title: title.trimmed, content: .note(note), goals: goal.map { [$0] } ?? [])
        value.content = .note(note)
        try value.validate()
        record = value
        entries = count
        skipped = omitted
    }

    func save(in library: Library, review: Bool, operation: UUID = UUID()) throws -> Saved {
        if review {
            let proposal = try Proposal(candidate: record, target: target, why: "Collected \(entries) entries from existing work.", role: "draft", turn: nil)
            let change = Record(id: operation.derived("review"), title: record.title, content: .proposal(proposal), goals: record.goals)
            return try library.save(change, author: "Collection", operation: operation)
        }
        return try library.save(record, base: target?.revision, author: "Collection", operation: operation)
    }
}

extension CommandService {
    func collect(_ args: CommandArguments, operation: UUID, goal: UUID?, state: LibraryState) throws -> Reply {
        let items = try args.required("items").split(separator: ",").map { token -> Saved in
            let parts = token.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
            let id = try args.id(String(parts[0]))
            if parts.count == 2 { return try library.dereference(Reference(record: id, revision: String(parts[1]))) }
            guard let item = state.current[id] else { throw Problem.message("One of the selected records is unavailable.") }
            return item
        }
        let target = try args.option("append").map { raw in
            try library.dereference(Reference(record: args.id(raw), revision: args.required("base")))
        }
        let title = try target?.title ?? args.argument(1)
        let batch = try StudyCollection(items: items, title: title, goal: goal, appendingTo: target, id: operation)
        let options = AgentOptions.load()
        let review = options.reviewDrafts || options.reviewChanges || args.values.contains("--review")
        let saved = try batch.save(in: library, review: review, operation: operation)
        return try .success(RecordSummary(saved, full: true))
    }
}
