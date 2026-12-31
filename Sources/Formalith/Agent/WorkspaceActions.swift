import Foundation
import Providers

extension WorkspaceTools {
    func workspaceAction(_ tool: String, input: ProviderJSON, reason: String) async throws -> String {
        guard let question, question.workspaceChat, question.allowsTool(tool), context.workspace == library.id,
              let chat = try? library.get(question.chat), chat.record.content.conversation?.workspace == true,
              !chat.record.archived, chat.record.goals.isEmpty else {
            throw Problem.message("Open workspace chat to use this action.")
        }
        if Self.settingsTools.contains(tool) {
            guard let preferences = hooks.preferences else { throw Problem.message("Open Settings on this Mac.") }
            if tool == "setting_catalog" { return await preferences.catalog }
            guard let key = StudyPreference(rawValue: try input.requiredValue("key")) else {
                throw Problem.message("Choose a study setting from setting_catalog.")
            }
            let value = try input.requiredValue("value").trimmed
            try key.check(value)
            let old = await preferences.value(key)
            if value == old { return "\(key.label) is already set to \(value)." }
            try await require("Change app setting", item: chat, path: "\(key.label) · \(old) → \(value)",
                              reason: reason, covered: false, confirmation: "All workspaces on this Mac")
            try await preferences.apply(key, from: old, to: value)
            return "Applied on this Mac · \(key.rawValue) · \(old) → \(value)"
        }
        guard options.access == .full else { throw Problem.message("Choose Full access to organize this workspace.") }
        switch tool {
        case "workspace_index":
            let directory = WorkspaceDirectory(try library.read(), excluding: context.excluded ?? [], chat: chat.id,
                                               selectedReply: context.selectedReply == true ? context.selection?.record : nil)
            let rawKind = input["kind"].string?.nonempty
            let kind = rawKind.flatMap(Kind.init(rawValue:))
            guard rawKind == nil || kind != nil, let offset = Int(input["offset"].string?.nonempty ?? "0") else {
                throw Problem.message("Choose an existing record type and a numeric offset.")
            }
            let parent = input["within"].string?.nonempty == nil ? nil : try input.recordID("within")
            let (text, rows) = try directory.page(kind: kind, within: parent, query: input["query"].string?.nonempty, offset: offset)
            observe(rows)
            return text
        case "create_subject":
            let title = try input.requiredValue("title").trimmed
            guard title.count <= 180, !title.contains(where: \.isNewline) else { throw Problem.message("Use a short subject name.") }
            var subject = Subject()
            if input["parent"].string?.nonempty != nil {
                let parent = try await read(input.recordID("parent"), reason: reason)
                guard question.mayAddSubfield, parent.kind == .subject else { throw Problem.message("Choose a subject for this subfield.") }
                subject.parent = parent.id
            }
            if let existing = try library.read().records(.subject).first(where: {
                available($0.id) && $0.record.content.subject?.parent == subject.parent && $0.title.caseInsensitiveCompare(title) == .orderedSame
            }) {
                observe([existing])
                return "Already exists · \(existing.id) @ \(existing.revision)"
            }
            let record = Record(title: title, content: .subject(subject))
            return try await describe(publish(record, reason: reason, role: "subject"))
        case "curate_record":
            return try await curate(input, reason: reason)
        default: throw Problem.message("Choose a workspace action.")
        }
    }

    private func curate(_ input: ProviderJSON, reason: String) async throws -> String {
        let item = try await read(input.recordID(), reason: reason)
        guard item.record.content.conversation?.workspace != true, item.revision == input["revision"].string else {
            throw Problem.message("Choose a current record outside workspace chat. Refresh workspace_index first.")
        }
        var record = item.record
        let action = try input.requiredValue("action")
        if action == "work-in" {
            guard item.kind == .goal else { throw Problem.message("Choose a work goal.") }
            home = StudyHome(goal: item.id, subjects: record.subjects, title: item.title, pending: false, reading: nil)
            return "New work for this turn will go in \(item.title)."
        }
        let value = try input.requiredValue("value").trimmed
        guard !value.contains(where: \.isNewline), value.count <= (action == "rename" ? 180 : 36) else {
            throw Problem.message("Use a single line, up to 36 characters for labels or 180 for titles.")
        }
        switch action {
        case "label": record.shortTitle = value
        case "rename": record.title = value
        case "step-label":
            let step = try input.recordID("step")
            guard var goal = record.content.goal, let index = goal.path.firstIndex(where: { $0.id == step }) else {
                throw Problem.message("Read the goal and choose a step in its current plan.")
            }
            goal.path[index].shortTitle = value
            record.content = .goal(goal)
        case "parent":
            var parent: UUID?
            if value != "root" {
                let destination = try await read(input.recordID("value"), reason: reason)
                guard destination.kind == item.kind, destination.id != item.id else {
                    throw Problem.message("Choose a different parent of the same type.")
                }
                parent = destination.id
            }
            switch record.content {
            case .subject(var subject): subject.parent = parent; record.content = .subject(subject)
            case .goal(var goal): goal.parent = parent; record.content = .goal(goal)
            default: throw Problem.message("Only subjects and goals have parents.")
            }
            try library.read().validateParent(of: record)
        case "add-subject", "remove-subject", "add-goal", "remove-goal":
            let destination = try await read(input.recordID("value"), reason: reason)
            let subject = action.hasSuffix("subject")
            guard destination.kind == (subject ? .subject : .goal), item.kind != .subject,
                  item.kind != .goal || subject else {
                throw Problem.message("File work in a subject or goal. Use parent to nest subjects or goals.")
            }
            var ids = subject ? record.subjects : record.goals
            if action.hasPrefix("add") {
                if !ids.contains(destination.id) { ids.append(destination.id) }
            } else {
                ids.removeAll { $0 == destination.id }
            }
            if subject { record.subjects = ids } else { record.goals = ids }
        default: throw Problem.message("Choose a naming or filing action.")
        }
        guard item.record != record else { return "Already filed or named as requested." }
        try record.validate()
        return try await describe(publish(record, target: item.ref, reason: reason, role: "filing"))
    }
}
