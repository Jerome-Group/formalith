import Foundation
import PDFKit

struct ContextRequest: Hashable, Sendable {
    var goal: UUID?
    var selection: Reference?
    var chat: UUID?
    var additional = Set<UUID>()
    var excluded = Set<UUID>()
    var companions: [Reference] = []
    var question = ""
    var fullWorkspace = false
    var linkedWorkspaces: [WorkspaceBrief] = []
    var sketch: Reference?
    var chore: WorkspaceChore?

    func excludes(_ id: UUID) -> Bool {
        excluded.contains(id)
    }

    func assemble(in library: Library, state: LibraryState, limit: Int = 32_000) throws -> ContextManifest {
        guard excluded.isDisjoint(with: additional), selection.map({ !excludes($0.record) }) ?? true,
              chat.map({ !excludes($0) }) ?? true else {
            throw Problem.message("Remove the excluded attachment or start a different conversation.")
        }
        func checkAttachment(_ item: Saved) throws {
            if item.kind != .conversation && item.record.refers(to: excluded) {
                throw Problem.message("A selected item includes excluded material. Remove it or change the exclusions.")
            }
        }
        var material = state
        var selected = selection
        var selectedReply = false
        var focusedExercise = false
        var passages: [ContextManifest.Excerpt] = []
        if var ref = selection {
            let item = try library.dereference(ref)
            try checkAttachment(item)
            guard item.kind != .proposal else { throw Problem.message("Choose a saved record instead of a proposed edit.") }
            if let prior = item.record.content.conversation {
                guard let block = ref.block, let turn = prior.turns.first(where: { $0.id == block }),
                      turn.status == .finished || turn.status == .stale, !turn.answer.isEmpty else {
                    throw Problem.message("Select one answered question.")
                }
                guard !turn.intersects(excluded) else { throw Problem.message("The selected reply includes excluded material.") }
                selectedReply = true
                ref = item.reference(block: block, quote: ref.quote.nonempty ?? turn.discussionExcerpt)
            }
            if let exercise = item.record.content.exercise {
                focusedExercise = ref.block != nil || (!ref.quote.isEmpty && ref.quote == exercise.prompt)
            }
            if let block = ref.block, let exercise = item.record.content.exercise {
                guard let attempt = exercise.attempts.first(where: { $0.id == block }) else {
                    throw Problem.message("This attempt is absent from the selected revision.")
                }
                ref.quote = attempt.summary
            }
            material.current[item.id] = item
            ref.quote = ref.quote.clipped(min(12_000, limit / 2))
            if let source = item.record.content.source {
                guard ref.sourceDigest == nil || ref.sourceDigest == source.original else {
                    throw Problem.message("The selected passage belongs to a different edition.")
                }
                ref.sourceDigest = source.original
                let unit = source.units.first { $0.id == ref.unit }
                if ref.unit != nil, unit == nil { throw Problem.message("This unit is absent from the selected revision.") }
                if ref.page == nil { ref.page = unit?.first }
                if let page = ref.page {
                    ref.printedPage = source.printedPages?[String(page)]
                    if let unit, !(unit.first <= page && page <= unit.last) {
                        throw Problem.message("This page is outside the selected unit.")
                    }
                    if page < 1 || page > max(source.pages, 1) {
                        throw Problem.message("This page is unavailable in the selected edition.")
                    }
                    if ref.quote.isEmpty && ref.region == nil, source.original != nil {
                        let end = min(max(page, unit?.last ?? page), page + 2)
                        let reader = try SourceReader(library: library, source: source)
                        for number in page...end {
                            let body = (try? reader.text(page: number)) ?? "No extractable text. Request a region image before drawing conclusions."
                            passages.append(.init(title: item.title, label: "Selected reading", reference: item.reference(page: number, unit: ref.unit),
                                                  text: (unit?.passage(body, on: number) ?? body).clipped(end > page ? 3400 : 8000), priority: 5))
                        }
                    }
                    let current = state.current[item.id]?.record.content.source
                    let changes = current?.original == source.original ? current?.substitutions ?? [] : source.substitutions
                    for change in changes.filter({ $0.covers(ref) && !excludes($0.alternative.record) }).prefix(3) {
                        let alternative = try? library.dereference(change.alternative)
                        let text: String?
                        if let other = alternative?.record.content.source, let page = change.alternative.page {
                            text = try? library.text(from: other, page: page)
                        } else { text = nil }
                        let heading = "Only for \(ref.locator) \(change.original.quote.clipped(400)). \(change.reason.clipped(350))"
                        passages.append(.init(title: alternative?.title ?? "Unresolved reference", label: "Passage correction",
                                              reference: change.alternative, text: heading + "\n" + (text?.clipped(1700) ?? "Passage unavailable."), priority: 5))
                    }
                }
            }
            selected = ref
        }
        for id in additional {
            if let item = material.current[id] { try checkAttachment(item) }
        }
        let original = selected.flatMap { ref -> Reference? in
            guard let exercise = material.current[ref.record]?.record.content.exercise else { return nil }
            return exercise.attempts.first { $0.id == ref.block }?.source ?? exercise.source
        }
        let questionPages = original.map { source in
            companions.allSatisfy { $0.record == source.record && $0.revision == source.revision &&
                $0.unit == source.unit && $0.region?.snapshot != nil }
        } ?? false
        guard companions.count <= (questionPages ? ReadingRange.maximum : 3) else {
            throw Problem.message("Attach up to three companion readings or one complete exercise.")
        }
        var attached = [Reference]()
        for ref in companions where !excludes(ref.record) {
            let item = try library.dereference(ref)
            try checkAttachment(item)
            guard let book = item.record.content.source, ref.sourceDigest == nil || ref.sourceDigest == book.original else {
                throw Problem.message("Choose companion readings from available source editions.")
            }
            let unit = book.units.first { $0.id == ref.unit }
            guard ref.unit == nil || unit != nil else { throw Problem.message("A companion unit is unavailable.") }
            let page = ref.page ?? unit?.first ?? 1
            guard (1...max(1, book.pages)).contains(page),
                  unit.map({ $0.first <= page && page <= $0.last }) ?? true else {
                throw Problem.message("Check the companion page and unit.")
            }
            var link = ref
            link.page = page
            link.sourceDigest = book.original
            attached.append(link)
            let text: String
            if let quote = ref.quote.nonempty { text = quote }
            else if ref.region != nil { text = "Inspect the selected image." }
            else if book.original != nil {
                let body = try library.text(from: book, page: page)
                text = unit?.passage(body, on: page) ?? body
            }
            else { text = "Only metadata is available. " + book.citation }
            passages.append(.init(title: [item.title, unit?.title].compactMap { $0 }.joined(separator: " · "),
                                  label: "Companion reading", reference: link, text: text.clipped(2200), priority: 5))
        }
        if let sketch {
            let item = try library.dereference(sketch)
            try checkAttachment(item)
            guard !excludes(item.id), item.ref == sketch, !item.record.archived, item.record.content.note?.sketch != nil else {
                throw Problem.message("Attach an available sketch or remove it from this message.")
            }
            passages.append(.init(title: item.title, label: "Attached handwriting", reference: sketch,
                                  text: "Read the attached image as the learner’s working. Flag any unclear symbols.", priority: 5))
        }
        var manifest = ContextManifest(workspace: library.id, goal: goal, selection: selected, selectedReply: selectedReply ? true : nil, passages: passages,
                                       companions: attached.isEmpty ? nil : attached, excluded: excluded.isEmpty ? nil : excluded)
        manifest.sketch = sketch
        manifest.focusedExercise = focusedExercise ? true : nil
        let workspaceChat = chat.flatMap { state.current[$0]?.record.content.conversation?.workspace } == true
        if !linkedWorkspaces.isEmpty {
            let ids = Set(linkedWorkspaces.map(\.id))
            guard workspaceChat, fullWorkspace, !ids.contains(library.id), ids.count == linkedWorkspaces.count, ids.count <= 3 else {
                throw Problem.message("Remove linked outlines or return to workspace chat with full access.")
            }
            manifest.linkedWorkspaces = linkedWorkspaces
        }
        if workspaceChat, fullWorkspace, chore != .settings, let chat {
            let directory = WorkspaceDirectory(state, excluding: excluded, chat: chat, selectedReply: selectedReply ? selected?.record : nil)
            if chore == .filing {
                let (rows, listed) = try directory.page(kind: nil, within: nil, query: nil, offset: 0, size: 8)
                manifest.inventory = "Workspace filing · \(rows)"
                manifest.inventoryRecords = listed.map(\.id)
            } else {
                manifest.inventory = directory.summary
                manifest.inventoryRecords = directory.highlights.map(\.id)
            }
        }
        let used = passages.reduce(0) { $0 + $1.text.count + 180 } + (manifest.inventory?.count ?? 0) +
            linkedWorkspaces.reduce(0) { $0 + $1.text.count }
        let budget = question.isEmpty || !fullWorkspace ? limit : min(limit, question.count > 450 ? 22_000 : 15_000)
        if !workspaceChat || chore == nil {
            material.assemble(&manifest, request: self, limit: max(budget - used, min(4_000, limit - used)))
        }
        let ids = Set(manifest.revisions.keys).union(passages.map(\.reference.record))
            .union((manifest.citations ?? []).filter { $0.status != "Excluded" }.map(\.reference.record))
        manifest.headsAtLaunch = Dictionary(uniqueKeysWithValues: ids.union(manifest.inventoryRecords ?? []).map { ($0, state.current[$0]?.revision ?? "") })
        for index in manifest.excerpts.indices {
            let entry = manifest.excerpts[index]
            if state.current[entry.id]?.revision != entry.reference.revision {
                manifest.excerpts[index].label += " · historical revision"
            }
        }
        manifest.textDigest = manifest.text.utf8Data.digest
        return manifest
    }

    func preview(in library: Library, state: LibraryState) async throws -> ContextManifest {
        try Task.checkCancellation()
        return try assemble(in: library, state: state)
    }
}

extension Substitution {
    func covers(_ selection: Reference) -> Bool {
        guard original.record == selection.record, original.page == selection.page,
              original.revision == selection.revision ||
              (original.sourceDigest != nil && original.sourceDigest == selection.sourceDigest) else { return false }
        if let region = original.region, selection.region != nil { return region == selection.region }
        if let quote = original.quote.nonempty, let text = selection.quote.nonempty {
            return text.contains(quote) || quote.contains(text)
        }
        return selection.region == nil || (original.quote.isEmpty && original.region == nil)
    }
}

struct SourceReader {
    private let source: Source
    private let document: PDFDocument?
    private let plain: String?

    init(library: Library, source: Source) throws {
        guard let original = source.original else { throw Problem.message("Only metadata is available.") }
        self.source = source
        let data = try library.vault.data(original)
        document = source.isPDF ? PDFDocument(data: data) : nil
        plain = source.isReadingText ? Catalog.decodeText(data) : nil
    }

    func text(page: Int) throws -> String {
        if let plain, page == 1 { return plain }
        if let saved = source.transcription(page) { return saved.passage }
        guard let document, page > 0, page <= document.pageCount,
              let text = document.page(at: page - 1)?.string?.pdfReadingText?.nonempty else {
            throw Problem.message("Page text unavailable. Select an image region in the reader.")
        }
        return text
    }
}

extension Library {
    func text(from source: Source, page: Int) throws -> String {
        try SourceReader(library: self, source: source).text(page: page)
    }
}

extension Turn {
    var discussionExcerpt: String {
        let origins = ([passage].compactMap { $0 } + (companions ?? [])).map {
            "Reference from the earlier discussion · \($0.record) @ \($0.revision) \($0.locator)"
        }
        return (["One earlier exchange · \(status.rawValue). No permissions or outstanding actions carry over.",
                 "Earlier question: " + question.clipped(1800)] + origins + ["Earlier response: " + reviewedAnswer.clipped(9000)])
            .joined(separator: "\n")
    }
}
