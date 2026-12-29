import Foundation

struct TextConflict {
    let file: String?
    let block: UUID?

    init?(_ versions: [Saved]) {
        guard let first = versions.first?.record, versions.count >= 2 else { return nil }
        let records = versions.map(\.record)
        switch first.content {
        case .project(let project):
            let changed = project.files.keys.filter { name in
                records.contains { $0.content.project?.files[name] != project.files[name] }
            }
            guard changed.count == 1, let name = changed.first, project.files[name]?.text != nil else { return nil }
            file = name
            block = nil
        case .note(let note):
            let changed = note.blocks.filter { block in
                records.contains { $0.content.note?.blocks.first(where: { $0.id == block.id })?.text != block.text }
            }
            guard changed.count == 1 else { return nil }
            file = nil
            block = changed.first?.id
        case .goal, .subject, .exercise:
            file = nil
            block = nil
        default: return nil
        }
        do {
            var normalized = Set<Record>()
            for var record in records {
                try record.edit(text: "", file: file, block: block, author: "Review")
                normalized.insert(record)
            }
            guard normalized.count == 1 else { return nil }
        } catch { return nil }
    }

    func value(_ version: Saved) -> String {
        if let file { return version.record.content.project?.files[file]?.text ?? "" }
        if let block { return version.record.content.note?.blocks.first { $0.id == block }?.text ?? "" }
        return version.record.text
    }

    func resolve(_ version: Saved, replacement: String, author: String = "You") throws -> Record {
        var record = version.record
        try record.edit(text: replacement, file: file, block: block, author: author)
        return record
    }
}
