import Foundation

extension Record {
    func attachingOriginal(_ url: URL, in library: Library) throws -> Record {
        let entries = try Catalog.importFile(url, into: library.vault)
        guard var next = content.source, entries.count == 1, let value = entries.first?.content.source,
              let digest = value.original else {
            throw Problem.message("Attach a single PDF or readable text file.")
        }
        if next.original == digest { return self }
        if next.original != nil {
            next.transcriptions = nil
            next.substitutions = []
            next.licence = ""
            next.rights = nil
            next.openPDF = nil
        }
        next.filename = value.filename
        next.original = digest
        next.pages = value.pages
        next.units = value.units
        next.printedPages = value.printedPages
        next.editionLinks = try library.compareEditions(of: id, with: next)
        next.catalogEvidence = (next.catalogEvidence ?? []) + (value.catalogEvidence ?? [])
        next.provenance = [next.provenance, value.provenance].compactMap(\.nonempty).joined(separator: "\n")
        next.origin = .supplied
        var updated = self
        updated.content = .source(next)
        return updated
    }
}

struct EditionSummary: Encodable {
    let id: String
    let link: Source.EditionLink
}

extension CommandService {
    func literature(_ request: Invocation, args: CommandArguments, state: LibraryState) async throws -> Reply {
        let op = request.operation
        if request.command == "discover" {
            let provider: Catalog.Provider = args.values.contains("--arxiv") ? .arxiv : .crossref
            guard args.values.contains("--keep") else {
                guard !args.values.contains("--pdf") else { throw Problem.message("Use --keep to identify the paper first.") }
                return try await .success(Catalog.discover(args.argument(1), via: provider))
            }
            let selection = try args.required("keep")
            let results = try await Catalog.discover(args.argument(1), via: provider)
            let matches = results.filter { result in
                guard let source = result.content.source else { return false }
                return source.url.nonempty == selection ||
                    (source.doi.nonempty != nil && Catalog.normalizeDOI(source.doi) == selection.lowercased())
            }
            guard matches.count == 1, var record = matches.first else {
                throw Problem.message("Select a unique result with --keep and its exact DOI or versioned URL.")
            }
            if let goal = try args.option("goal").map(args.id) {
                guard state.current[goal]?.kind == .goal else { throw Problem.message("Choose a work goal.") }
                record.goals = [goal]
            }
            record.id = op
            if args.values.contains("--pdf") { record = try await Catalog.downloadPDF(for: record, into: library.vault) }
            try await prepare()
            try Task.checkCancellation()
            if let receipt = try library.vault.receipt(op) {
                let first = try Saved(receipt)
                guard first.author == "Discovery", first.record.goals == record.goals,
                      let source = record.content.source, let stored = first.record.content.source,
                      stored.url == source.url, stored.doi == source.doi, stored.original == source.original else {
                    throw Problem.message("This operation was used for another discovery.")
                }
                return try .success(RecordSummary(first, full: true))
            }
            return try .success(RecordSummary(library.save(record, author: "Discovery", operation: op), full: true))
        }
        let id = try args.id(args.argument(1))
        guard let item = state.current[id], !item.record.archived, item.revision == (try args.required("base")) else {
            throw Problem.message("Check the current document revision first.")
        }
        var record = item.record
        if request.command == "edition" {
            let keep = args.values.contains("--keep-original")
            let page = args.option("page").flatMap(Int.init)
            guard keep != args.values.contains("--page"), keep || page != nil,
                  let link = record.content.source?.editionLinks?.first(where: { $0.id == args.option("link") }) else {
                throw Problem.message("Choose an edition link with either --page or --keep-original.")
            }
            let revised = try record.decidingPage(link, page: page, reason: args.required("reason"))
            return try .success(RecordSummary(library.save(revised, base: item.revision, author: "Page comparison", operation: op), full: true))
        }
        if request.command == "cite" {
            let ref = try Reference(record: args.id(args.required("source")), revision: args.required("revision"))
            let source = try library.dereference(ref)
            guard var project = record.content.project else { throw Problem.message("Select a manuscript.") }
            let key: String
            if let raw = args.option("offset") {
                guard let offset = Int(raw), offset >= 0 else { throw Problem.message("Enter a UTF-16 cursor offset.") }
                let range = NSRange(location: offset, length: 0)
                key = try project.insertCitation(source, in: args.option("file") ?? project.root, range: range, id: op).key
            } else {
                guard args.option("file") == nil else { throw Problem.message("Supply --offset to insert at a cursor position.") }
                key = try project.cite(source, id: op)
            }
            if state.current[source.id]?.revision != source.revision, let i = project.citations.firstIndex(where: { $0.key == key }) {
                project.citations[i].pinned = true
            }
            record.content = .project(project)
            let saved = try library.save(record, base: item.revision, author: "Citation", operation: op)
            return try .success(["key": key, "revision": saved.revision, "id": saved.id.uuidString])
        }
        guard item.kind == .source, args.values.filter({ ["--attach", "--doi", "--pdf"].contains($0) }).count == 1 else {
            throw Problem.message("Select a source and one of --attach FILE, --doi or --pdf.")
        }
        if args.values.contains("--pdf") { record = try await Catalog.downloadPDF(for: item.record, into: library.vault) }
        else if args.values.contains("--doi") { record = try await Catalog.enrich(item.record) }
        else { record = try item.record.attachingOriginal(args.url(args.required("attach")), in: library) }
        try await prepare()
        try Task.checkCancellation()
        let saved = try record == item.record ? item : library.save(record, base: item.revision, author: "Source update", operation: op)
        return try .success(RecordSummary(saved, full: true))
    }
}
