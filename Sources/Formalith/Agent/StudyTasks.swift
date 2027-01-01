import Foundation
import Providers

extension WorkspaceTools {
    func makeNote(_ arguments: ProviderJSON, reason: String) async throws -> String {
        guard let kind = Note.Kind(rawValue: arguments["kind"].string ?? "Study") else {
            throw Problem.message("Choose an available note kind.")
        }
        let extra = arguments["sections"]
        guard extra == .null || extra.array != nil else {
            throw Problem.message("Give additional sections as an ordered list of roles and text.")
        }
        guard (extra.array?.count ?? 0) < Self.maxNoteSections else {
            throw Problem.message("Use at most \(Self.maxNoteSections) sections in one note.")
        }
        let sources = [context.selection].compactMap { $0 } + (context.companions ?? [])
        var remaining = 200_000
        var blocks: [Block] = []
        for section in [arguments] + (extra.array ?? []) {
            let name = section["role"] == .null && blocks.isEmpty ? Block.Role.paragraph.rawValue : section["role"].string
            let text = try section.requiredValue("text")
            let hasHeading = name.map { ["Lemma", "Corollary", "Proposition"].contains($0) && text.hasPrefix($0 + " ") } == true
            guard let name, let role = hasHeading ? Block.Role.paragraph : Block.Role(rawValue: name) else {
                throw Problem.message("Use Paragraph for a named statement in section \(blocks.count + 1), or choose a listed role.")
            }
            remaining -= text.utf8.count
            guard remaining >= 0 else { throw Problem.message("Keep a note within 200,000 bytes.") }
            var block = Block(role: role, text: text, author: "Agent")
            if role != .code && role != .equation { block.inlineLinks = citations.bind(&block.text) }
            for link in block.inlineLinks ?? [] where link.text.hasPrefix("[[") {
                if let ref = link.resolved, !block.citations.contains(ref) { block.citations.append(ref) }
            }
            if block.inlineLinks == nil && extra.array?.isEmpty != false { block.citations = sources }
            blocks.append(block)
        }
        let note = Note(type: kind, originGoal: goalID, blocks: blocks, sources: sources, draft: true)
        let record = Record(title: try arguments.requiredValue("title"), content: .note(note), goals: goalIDs)
        return try await saveDraft(record, reason: reason)
    }

    func bindPremise(_ input: ProviderJSON, reason: String) async throws -> String {
        let target = try citations.exact(input.requiredValue("step"))
        var ref = try citations.exact(input.requiredValue("premise"))
        let item = try await read(target.record, reason: reason)
        let source = try await read(ref.record, reason: reason)
        guard let block = target.block, let step = item.record.content.note?.blocks.first(where: { $0.id == block }),
              item.revision == target.revision, source.revision == ref.revision else {
            throw Problem.message("Choose a current note section and premise. Read the latest versions first.")
        }
        if let part = source.record.content.note?.blocks.first(where: { $0.id == ref.block }) {
            ref.quote = part.text.clipped(5000)
        } else if source.record.content.source != nil, ref.page != nil {
            ref = try library.pin(ref, rectangle: nil, quote: nil)
        } else {
            throw Problem.message("Use one exact note section or local source page as the premise.")
        }
        guard !step.premises.contains(where: { use in
            let old = use.current
            return old.record == ref.record && old.block == ref.block && old.unit == ref.unit && old.page == ref.page
        }) else {
            return "Already a premise for this step. " + describe(item)
        }
        try await require("Bind premise", item: item, path: block.uuidString, reason: reason, covered: false)
        let record = try library.read().bindingPremise(to: item, block: block, reference: ref, reason: reason,
                                                        requirement: input["requirement"].string)
        let explanation = "Uses \(source.title). " + reason
        return try await describe(publish(record, target: target, reason: explanation, role: "premise"))
    }

    func reviseReading(_ arguments: ProviderJSON) async throws -> String {
        guard let goal = goalID else { throw Problem.message("Choose a work goal first.") }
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

    private static func readingPages(_ field: ProviderJSON) throws -> [Int] {
        if field == .null { return [1] }
        let invalid = Problem.message("Choose up to six distinct PDF pages, e.g. 3-5,9.")
        guard let input = field.string ?? field.integer.map(String.init), input.utf8.count <= 128 else { throw invalid }
        var result: [Int] = []
        for span in input.replacingOccurrences(of: "–", with: "-").split(separator: ",", omittingEmptySubsequences: false) {
            let terms = span.split(separator: "-", omittingEmptySubsequences: false).map { String($0).trimmed }
            guard terms.count <= 2, let first = terms.first.flatMap(Int.init), first > 0,
                  let last = terms.last.flatMap(Int.init), last >= first, last - first < 6 - result.count else { throw invalid }
            for page in first...last {
                guard !result.contains(page) else { throw invalid }
                result.append(page)
            }
        }
        return result
    }

    func passage(_ arguments: ProviderJSON, reason: String) async throws -> (item: Saved, pages: [Int]) {
        let pages = try Self.readingPages(arguments["page"])
        let id = try arguments.recordID()
        let version = arguments["revision"].string
        if let pinned = home?.reading, pinned.record == id, available(id), let digest = pinned.sourceDigest,
           version == nil || version == pinned.revision, changes[id] != nil {
            let original = try library.dereference(pinned)
            guard original.record.content.source?.original == digest, original.contains(pinned) else {
                throw Problem.message("The original study edition is unavailable.")
            }
            return (original, pages)
        }
        if changes[id] == nil {
            let choices = ([context.selection].compactMap { $0 } + (context.companions ?? []).filter { pages.contains($0.page ?? 1) })
                .filter { $0.record == id && (version == nil || version == $0.revision) }
            if let ref = choices.first {
                guard choices.allSatisfy({ $0.revision == ref.revision }) else {
                    throw Problem.message("Specify which of the attached editions to read by revision.")
                }
                let item = try library.dereference(ref)
                let selected = context.selection?.record == id && context.selection?.revision == ref.revision
                let attached = Set(choices.compactMap(\.page))
                if !selected && !pages.allSatisfy(attached.contains) {
                    try await require("Read", item: item, reason: reason, covered: context.revisions[id] == item.revision)
                }
                return (item, pages)
            }
        }
        let item = try await read(id, reason: reason)
        guard version == nil || version == item.revision else { throw Problem.message("Attach that exact revision first.") }
        return (item, pages)
    }
}
