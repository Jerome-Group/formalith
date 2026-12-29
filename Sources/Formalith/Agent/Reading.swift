import Foundation
import PDFKit

struct ContextRequest: Hashable, Sendable {
    var goal: UUID?
    var selection: Reference?
    var chat: UUID?
    var additional = Set<UUID>()
    var excluded = Set<UUID>()

    func excludes(_ id: UUID) -> Bool {
        excluded.contains(id) && id != selection?.record && !additional.contains(id)
    }

    func assemble(in library: Library, state: LibraryState, limit: Int = 32_000) throws -> ContextManifest {
        var material = state
        var selected = selection
        var passages: [ContextManifest.Excerpt] = []
        if var ref = selection {
            let item = try library.dereference(ref)
            guard ![.conversation, .proposal].contains(item.kind) else {
                throw Problem.message("Attach a source, note, result or project.")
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
                    if source.isPDF && !(page > 0 && page <= source.pages) {
                        throw Problem.message("This page is unavailable in the selected edition.")
                    }
                    if ref.quote.isEmpty && ref.region == nil, source.original != nil {
                        let end = min(max(page, unit?.last ?? page), page + 2)
                        let reader = try SourceReader(library: library, source: source)
                        for number in page...end {
                            let body = (try? reader.text(page: number)) ?? "No extractable text. Request a region image before drawing conclusions."
                            passages.append(.init(title: item.title, label: "Selected reading", reference: item.reference(page: number, unit: ref.unit),
                                                  text: body.clipped(end > page ? 3400 : 8000), priority: 5))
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
        var manifest = ContextManifest(workspace: library.id, goal: goal, selection: selected, passages: passages)
        let used = passages.reduce(0) { $0 + $1.text.count + 180 }
        material.assemble(&manifest, request: self, limit: limit - used)
        let ids = Set(manifest.revisions.keys).union(passages.map(\.reference.record))
            .union((manifest.citations ?? []).filter { $0.status != "Excluded" }.map(\.reference.record))
        manifest.headsAtLaunch = Dictionary(uniqueKeysWithValues: ids.map { ($0, state.current[$0]?.revision ?? "") })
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
        plain = source.isPDF ? nil : String(data: data, encoding: .utf8)
    }

    func text(page: Int) throws -> String {
        if let plain, page == 1 { return plain }
        if let saved = source.transcription(page) { return saved.passage }
        guard let document, page > 0, page <= document.pageCount,
              let text = document.page(at: page - 1)?.string?.nonempty else {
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
