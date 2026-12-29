import Foundation
import Providers

extension WorkspaceTools {
    func makeNote(_ arguments: ProviderJSON, reason: String) async throws -> String {
        guard let kind = Note.Kind(rawValue: arguments["kind"].string ?? "Study"),
              let role = Block.Role(rawValue: arguments["role"].string ?? "Paragraph") else {
            throw Problem.message("Choose an available note kind and section role.")
        }
        let sources = [context.selection].compactMap { $0 } + (context.companions ?? [])
        let block = Block(role: role, text: try arguments.requiredValue("text"), citations: sources, author: "Agent")
        let note = Note(type: kind, originGoal: context.goal, blocks: [block], sources: sources, draft: true)
        let record = Record(title: try arguments.requiredValue("title"), content: .note(note), goals: context.goal.map { [$0] } ?? [])
        return try await describe(publish(record, reason: reason, role: "draft"))
    }

    func reviseReading(_ arguments: ProviderJSON) async throws -> String {
        guard let goal = context.goal else { throw Problem.message("Choose a work goal first.") }
        let reason = try arguments.requiredValue("why")
        let item = try await read(goal, reason: reason)
        let key = try arguments.recordID("step")
        guard var plan = item.record.content.goal, try arguments.requiredValue("revision") == item.revision,
              let start = plan.path.firstIndex(where: { $0.id == key }), plan.path[start].stage != .done else {
            throw Problem.message("Choose an unfinished step in the current revision of this goal.")
        }
        var step = plan.path.remove(at: start)
        if let raw = arguments["stage"].string {
            guard let stage = Milestone.Stage(rawValue: raw), stage != .done else {
                throw Problem.message("Only the reader can mark a step completed.")
            }
            step.stage = stage
        }
        if let title = arguments["title"].string?.nonempty { step.title = title }
        step.author = "Agent"
        step.reason = reason
        var end = start
        if arguments["before"].string != nil {
            let before = try arguments.recordID("before")
            guard let index = plan.path.firstIndex(where: { $0.id == before }) else {
                throw Problem.message("Choose a different step to move this reading before.")
            }
            end = index
        }
        try await require("Revise reading", item: item, path: key.uuidString, reason: reason, covered: mode == .teach || mode == .edit)
        plan.path.insert(step, at: end)
        var record = item.record
        record.content = .goal(plan)
        return try await describe(publish(record, target: item.ref, reason: reason, role: "reading"))
    }

    func passage(_ arguments: ProviderJSON, reason: String) async throws -> Saved {
        let id = try arguments.recordID()
        let version = arguments["revision"].string
        let page = arguments["page"].string.flatMap(Int.init) ?? 1
        if changes[id] == nil {
            let choices = ([context.selection].compactMap { $0 } + (context.companions ?? []).filter { $0.page == page })
                .filter { $0.record == id && (version == nil || version == $0.revision) }
            if let ref = choices.first {
                guard choices.allSatisfy({ $0.revision == ref.revision }) else {
                    throw Problem.message("Specify which of the attached editions to read by revision.")
                }
                return try library.dereference(ref)
            }
        }
        let item = try await read(id, reason: reason)
        guard version == nil || version == item.revision else { throw Problem.message("Attach that exact revision first.") }
        return item
    }
}

