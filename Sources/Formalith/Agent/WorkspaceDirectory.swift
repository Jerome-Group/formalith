import Foundation

struct WorkspaceBrief: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let name: String
    let titles: [String]
    var text: String { ([name] + titles).joined(separator: "\n") }

    init(library: Library, excluding current: UUID) throws {
        guard library.id != current else { throw Problem.message("Choose a different workspace.") }
        let state = try library.read()
        id = library.id
        name = library.root.lastPathComponent.clipped(90)
        titles = state.active.filter { [.subject, .goal].contains($0.kind) }.prefix(40).map { item in
            let kind = item.kind == .goal ? "Goal" : item.record.content.subject?.parent == nil ? "Subject" : "Subfield"
            return kind + " · " + item.title.split(whereSeparator: \.isWhitespace).joined(separator: " ").clipped(110)
        }
        guard !titles.isEmpty else { throw Problem.message("There are no active goals or subjects to share.") }
    }
}

struct WorkspaceDirectory {
    let items: [Saved]
    private let visible: Set<UUID>

    init(_ state: LibraryState, excluding excluded: Set<UUID>, chat: UUID, selectedReply: UUID?) {
        items = state.active.filter { item in
            item.id != chat && item.id != selectedReply && item.kind != .proposal &&
                !excluded.contains(item.id) && !item.record.refers(to: excluded)
        }
        visible = Set(items.map(\.id))
    }

    var highlights: [Saved] { Array(items.lazy.filter { [.subject, .goal].contains($0.kind) }.prefix(14)) }

    var summary: String {
        let counts = Dictionary(grouping: items, by: \.kind)
        let totals = Kind.allCases.compactMap { kind in counts[kind].map { "\(kind.rawValue) \($0.count)" } }
        let labels = highlights.map { "\($0.kind.rawValue) · \($0.title.clipped(90))" }
        return (["Workspace inventory · " + totals.joined(separator: " · ")] + labels).joined(separator: "\n")
    }

    func page(kind: Kind?, within: UUID?, query: String?, offset: Int, size: Int = 20) throws -> (String, [Saved]) {
        guard offset >= 0, within.map(visible.contains) ?? true else { throw Problem.message("Choose a visible folder and a valid offset.") }
        let matching = items.filter { item in
            if let kind, item.kind != kind { return false }
            if let within, !item.record.subjects.contains(within), !item.record.goals.contains(within),
               item.record.content.subject?.parent != within, item.record.content.goal?.parent != within { return false }
            if let query, !item.title.localizedCaseInsensitiveContains(query), !item.record.displayTitle.localizedCaseInsensitiveContains(query) { return false }
            return true
        }.sorted { $0.id.uuidString < $1.id.uuidString }
        let items = Array(matching.dropFirst(offset).prefix(size))
        var rows = ["\(matching.count) matches" + (offset < matching.count - items.count ? " · next offset \(offset + items.count)" : "")]
        for item in items {
            let record = item.record
            let parent = record.content.subject?.parent ?? record.content.goal?.parent
            let memberships = record.subjects + record.goals + [parent].compactMap { $0 }
            let parents = memberships.filter(visible.contains).prefix(5).map(\.uuidString)
            var line = "\(item.kind.rawValue) \(item.id) @ \(item.revision) · \(item.title.clipped(120))"
            if let title = record.shortTitle { line += " · label " + title.clipped(36) }
            if !parents.isEmpty { line += " · filed under " + parents.joined(separator: ", ") }
            rows.append(line)
        }
        return (rows.joined(separator: "\n"), items)
    }
}
