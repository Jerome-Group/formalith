import Foundation

struct RevisionDiff: Encodable, Sendable {
    struct Line: Encodable, Sendable {
        var before: Int?
        var after: Int?
        var text: String
    }
    let original: String
    let revised: String
    let structured: Bool
    let file: String?
    let replacementsGrouped: Bool
    let lines: [Line]
    var added: Int { lines.filter { $0.before == nil }.count }
    var removed: Int { lines.filter { $0.after == nil }.count }

    init(_ before: Saved, _ after: Saved, file: String? = nil, structured: Bool = false) throws {
        guard before.id == after.id else { throw Problem.message("Compare versions of the same record.") }
        original = before.revision
        revised = after.revision
        self.file = file
        let a = try Self.content(before.record, file: file, structured: structured)
        let b = try Self.content(after.record, file: file, structured: structured)
        self.structured = structured || (file == nil && a == b && before.record != after.record)
        let start = self.structured && !structured ? try Self.content(before.record, structured: true) : a
        let end = self.structured && !structured ? try Self.content(after.record, structured: true) : b
        let old = start.components(separatedBy: "\n")
        let new = end.components(separatedBy: "\n")
        var prefix = 0, suffix = 0
        let count = min(old.count, new.count)
        while prefix < count && old[prefix] == new[prefix] { prefix += 1 }
        while suffix < count - prefix && old[old.count - 1 - suffix] == new[new.count - 1 - suffix] { suffix += 1 }
        let left = Array(old[prefix..<(old.count - suffix)])
        let right = Array(new[prefix..<(new.count - suffix)])
        guard left.count + right.count <= 100_000 else {
            throw Problem.message("Too many changed lines for a text diff. Use the side-by-side view.")
        }
        let grouped = left.count > 0 && right.count > 0 && left.count * right.count > 1_000_000
        replacementsGrouped = grouped
        var deletions = Set<Int>(), additions = Set<Int>()
        if !grouped {
            for difference in right.difference(from: left) {
                switch difference {
                case .insert(let at, _, _): additions.insert(at)
                case .remove(let at, _, _): deletions.insert(at)
                }
            }
        }
        var result: [Line] = []
        var i = 0, j = 0
        while i < left.count || j < right.count {
            if i < left.count && (grouped || deletions.contains(i)) {
                result.append(Line(before: i + prefix + 1, text: left[i]))
                i += 1
            } else if j < right.count && (grouped || additions.contains(j)) {
                result.append(Line(after: j + prefix + 1, text: right[j]))
                j += 1
            } else {
                guard i < left.count, j < right.count, left[i] == right[j] else {
                    throw Problem.message("Unable to align these versions. Use the side-by-side view.")
                }
                result.append(Line(before: i + prefix + 1, after: j + prefix + 1, text: left[i]))
                i += 1
                j += 1
            }
        }
        lines = result
    }

    static func content(_ record: Record, file: String? = nil, structured: Bool = false) throws -> String {
        if structured { return String(decoding: try Codec.encode(record, pretty: true), as: UTF8.self) }
        if let file, let project = record.content.project {
            switch project.files[file] {
            case .asset(let digest): return "Asset \(digest)"
            case .text(let text): return text
            case nil: return ""
            }
        }
        return record.content.goal?.summaryWithPath ?? record.text
    }
}

