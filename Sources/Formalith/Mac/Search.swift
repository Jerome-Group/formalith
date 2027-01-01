import Foundation
import PDFKit

struct Passage: Codable, Identifiable, Sendable {
    var title: String
    var text: String
    var reference: Reference
    var id: Reference { reference }
}

struct SearchResults: Codable, Sendable {
    enum Coverage: String, Codable { case complete, partial, unavailable }
    var coverage: Coverage = .complete
    var passages: [Passage] = []
    var metadata: [Reference] = []
    var unavailable: [String] = []
    var generation: String?
    var query: String
    var count = 0
    var engine: String
    var message: String?
}

extension Saved {
    func matchesMetadata(_ query: String) -> Bool {
        query.isEmpty || title.localizedCaseInsensitiveContains(query) ||
        record.tags.contains { $0.localizedCaseInsensitiveContains(query) } ||
        record.content.source?.filename.localizedCaseInsensitiveContains(query) == true ||
        record.content.project?.files.keys.contains { $0.localizedCaseInsensitiveContains(query) } == true
    }
}

enum PassageSearch {
    enum Intent { case strict, tutor }

    private struct Batch: Codable {
        var schema = 2
        let workspace: UUID
        var passages: [Passage] = []
    }

    static func run(_ query: String, library: Library, entries: [Saved], literal: Bool, intent: Intent = .strict,
                    pending: Int = 0, progress: @Sendable (String) -> Void = { _ in },
                    partial: (@Sendable (SearchResults) -> Void)? = nil) throws -> SearchResults {
        var result = SearchResults(query: query, engine: literal ? "Literal scan" : "Tantivy")
        result.metadata = entries.lazy.filter { $0.matchesMetadata(query) }.prefix(100).map(\.ref)
        guard !query.trimmed.isEmpty else { result.engine = "Titles"; return result }
        guard query.utf8.count <= 8192 else { throw Problem.message("Limit search to 8 KiB.") }
        if pending > 0 { result.unavailable.append("\(pending) workspace files are still arriving.") }
        let batch = Batch(workspace: library.id)
        do {
            if literal {
                _ = try collect(batch, entries: entries, library: library, folder: nil, result: &result)
            } else {
                try SearchCache(library).withIndex { folder in
                    guard let url = Device.search else { throw Problem.message("Passage search is unavailable. Reinstall the helper or try a literal scan.") }
                    let helper = SearchHelper(url: url, cache: folder.appendingPathComponent("search-v1"))
                    let batch = try collect(batch, entries: entries, library: library, folder: folder, result: &result)
                    try ranked(batch, entries: entries, helper: helper, intent: intent, result: &result, progress: progress, partial: partial)
                }
            }
            if !result.unavailable.isEmpty { result.coverage = .partial }
            return result
        } catch is CancellationError { throw CancellationError() }
        catch {
            result.coverage = result.passages.isEmpty ? .unavailable : .partial
            result.message = error.localizedDescription
            result.unavailable.append(error.localizedDescription)
            return result
        }
    }

    private static func ranked(_ batch: Batch, entries: [Saved], helper: SearchHelper, intent: Intent, result: inout SearchResults,
                               progress: @Sendable (String) -> Void, partial: (@Sendable (SearchResults) -> Void)?) throws {
        try Task.checkCancellation()
        let bytes = try Codec.encode(batch)
        guard bytes.count <= 512 << 20 else { throw Problem.message("Limit the search to one goal. This index exceeds 512 MiB.") }
        let hash = bytes.digest
        let location = helper.cache.appendingPathComponent(hash)
        let manager = FileManager.default
        if let partial, !manager.fileExists(atPath: location.path),
           let previous = try? previousHits(helper, batch: batch, query: result.query, entries: entries) {
            result.passages = previous.passages
            result.generation = previous.generation
            partial(previous)
        }
        for attempt in 0...1 {
            try Task.checkCancellation()
            do {
                if !manager.fileExists(atPath: location.path) || attempt == 1 {
                    progress("Indexing \(batch.passages.count) passages")
                    try SearchCache.build(in: helper.cache) {
                        if manager.fileExists(atPath: location.path) {
                            if attempt == 0 { return }
                            let quarantine = helper.cache.appendingPathComponent(".invalid-\(UUID())")
                            try manager.moveItem(at: location, to: quarantine)
                        }
                        let built = try helper.execute("index", generation: hash, input: bytes)
                        guard built.count == batch.passages.count else { throw Problem.message("The new index is incomplete.") }
                    }
                }
                progress("Searching saved passages")
                let response: SearchHelper.Response
                do {
                    response = try helper.execute("query", generation: hash, input: result.query.utf8Data)
                } catch SearchHelper.Failure.syntax where intent == .tutor {
                    let query = result.query
                    result.generation = hash
                    result.passages = []
                    for row in batch.passages {
                        try Task.checkCancellation()
                        guard row.text.contains(query) || row.title.contains(query) else { continue }
                        result.passages.append(snippet(row, query: query))
                        if result.passages.count == 100 { break }
                    }
                    if !result.passages.isEmpty {
                        result.engine = "Exact text"
                        return
                    }
                    let terms = query.split { !$0.isLetter && !$0.isNumber }
                    guard !terms.isEmpty, terms.count <= 64 else { return }
                    let words = terms.map { "\"\($0)\"" }.joined(separator: " ")
                    guard words.utf8.count <= 8192 else { return }
                    result.engine = "All words"
                    response = try helper.execute("query", generation: hash, input: words.utf8Data)
                }
                guard response.count == batch.passages.count else { throw Problem.message("Incomplete search reply.") }
                try? manager.setAttributes([.modificationDate: Date()], ofItemAtPath: location.path)
                result.generation = hash
                result.passages = response.hits.map { snippet(batch.passages[$0.position], query: result.query) }
                return
            } catch let failure as SearchHelper.Failure { throw failure }
            catch {
                try Task.checkCancellation()
                if attempt == 1 { throw error }
                progress("Restarting passage search")
                Thread.sleep(forTimeInterval: 0.15)
            }
        }
    }

    private static func previousHits(_ helper: SearchHelper, batch: Batch, query: String, entries: [Saved]) throws -> SearchResults? {
        let candidates = try FileManager.default.contentsOfDirectory(at: helper.cache, includingPropertiesForKeys: [.contentModificationDateKey])
            .filter { $0.lastPathComponent.count == 64 && $0.lastPathComponent.allSatisfy(\.isHexDigit) }
        func modified(_ folder: URL) -> Date {
            (try? folder.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
        let current = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0.revision) })
        for folder in candidates.sorted(by: { modified($0) > modified($1) }).prefix(2) {
            try Task.checkCancellation()
            let hash = folder.lastPathComponent
            guard let bytes = try? Data(contentsOf: folder.appendingPathComponent("input.json"), options: .mappedIfSafe),
                  bytes.count < 32 << 20, bytes.digest == hash, let input = try? Codec.decode(Batch.self, bytes),
                  input.workspace == batch.workspace, input.schema == batch.schema,
                  input.passages.allSatisfy({ current[$0.reference.record] != nil }) else { continue }
            let reply = try helper.execute("query", generation: hash, input: query.utf8Data)
            guard reply.count == input.passages.count else { return nil }
            let verified = reply.hits.compactMap { hit -> Passage? in
                let row = input.passages[hit.position]
                guard current[row.reference.record] == row.reference.revision else { return nil }
                return snippet(row, query: query)
            }
            if verified.isEmpty { return nil }
            return SearchResults(coverage: .partial, passages: verified, generation: hash, query: query, engine: "Earlier index")
        }
        return nil
    }

    private static func collect(_ input: Batch, entries: [Saved], library: Library, folder: URL?,
                                result: inout SearchResults) throws -> Batch {
        var batch = input
        var budget = SearchBudget(literal: folder == nil)
        for entry in entries.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            try Task.checkCancellation()
            if budget.exhausted { break }
            let rows = try passages(entry, library: library, folder: folder, budget: &budget, unavailable: &result.unavailable)
            result.count += rows.count
            if folder == nil {
                for row in rows where row.text.contains(result.query) || row.title.contains(result.query) {
                    result.passages.append(snippet(row, query: result.query))
                    if result.passages.count == 100 { break }
                }
                if result.passages.count == 100 {
                    result.unavailable.append("Stopped at 100 literal matches.")
                    break
                }
            } else { batch.passages.append(contentsOf: rows) }
        }
        try Task.checkCancellation()
        if let reason = budget.stop { result.unavailable.append(reason) }
        return batch
    }


    private static func passages(_ item: Saved, library: Library, folder: URL?, budget: inout SearchBudget,
                                 unavailable: inout [String]) throws -> [Passage] {
        var rows: [Passage] = []
        func append(_ text: String, _ reference: Reference) {
            guard budget.accept(text), !text.trimmed.isEmpty else { return }
            rows.append(Passage(title: item.title, text: text, reference: reference))
        }
        switch item.record.content {
        case .source(let source):
            append(item.record.text, item.ref)
            guard let asset = source.original else { unavailable.append(item.title); break }
            do {
                let pages = try extract(source, asset: asset, library: library, folder: folder, budget: &budget)
                var missing = 0
                for (index, page) in pages.enumerated() {
                    let saved = source.transcription(index + 1)
                    guard let text = saved?.passage ?? page.pdfReadingText else { missing += 1; continue }
                    append(text, item.reference(page: index + 1, quote: saved.map { "[\($0.label)]" } ?? ""))
                }
                if pages.isEmpty || missing > 0 { unavailable.append("\(item.title) · \(max(1, missing)) pages without text") }
            } catch is CancellationError { throw CancellationError() }
            catch { unavailable.append("\(item.title) · Could not read the original within the \(budget.assetLimit >> 20) MiB limit.") }

        case .note(let note):
            for block in note.blocks { append(block.text, item.reference(block: block.id)) }
        case .project(let project):
            for name in project.files.keys.sorted() {
                guard let value = project.files[name]?.text else { continue }
                for (line, text) in value.components(separatedBy: "\n").enumerated() {
                    if budget.exhausted { break }
                    append(text, item.reference(file: name, line: line + 1))
                }
            }
        case .conversation(let chat):
            for turn in chat.turns { append(turn.question + "\n" + turn.answer, item.reference(block: turn.id)) }
        case .exercise(let exercise):
            append(exercise.prompt, item.ref)
            for attempt in exercise.attempts {
                append(attempt.summary + "\n" + attempt.feedback, item.reference(block: attempt.id))
            }
        case .annotation(let mark): append([mark.passage.quote, mark.question, mark.idea, mark.answer].joined(separator: "\n"), item.ref)
        case .goal(let goal): append(([goal.objective, goal.decisions, goal.notation, goal.progress, goal.questions] + goal.path.map(\.title)).joined(separator: "\n"), item.ref)
        default: append(item.record.text, item.ref)
        }
        if rows.isEmpty { append(item.title, item.ref) }
        return rows
    }

    private static func snippet(_ row: Passage, query: String) -> Passage {
        var row = row
        let text = row.text
        let term = query.split(whereSeparator: { $0.isWhitespace || $0 == "\"" }).first.map(String.init) ?? query
        let middle = text.range(of: term, options: .caseInsensitive)?.lowerBound ?? text.startIndex
        let start = text.index(middle, offsetBy: -65, limitedBy: text.startIndex) ?? text.startIndex
        let quote = String(text[start...].prefix(225))
        let label = row.reference.quote
        row.reference.quote = label.isEmpty || quote.hasPrefix(label) ? quote : label + " " + quote
        row.text = row.reference.quote.replacingOccurrences(of: "\n", with: " ")
        return row
    }


    private struct Extract: Codable {
        var pages: [String]
        var checksum: String
    }

    private static func extract(_ source: Source, asset: String, library: Library, folder: URL?,
                                budget: inout SearchBudget) throws -> [String] {
        let cached = folder?.appendingPathComponent("extract-v1/\(asset).json")
        if let cached, let data = try? Data(contentsOf: cached, options: .mappedIfSafe), data.count <= 64 << 20,
           let original = try? Codec.decode(Extract.self, data),
           try (asset.utf8Data + Codec.encode(original.pages)).digest == original.checksum {
            return original.pages
        }
        let data = try library.vault.readAsset(asset, limit: budget.assetLimit)
        budget.assets += data.count
        var pages: [String] = []
        if source.isPDF, let document = PDFDocument(data: data) {
            var length = 0
            for index in 0..<document.pageCount {
                try Task.checkCancellation()
                if budget.exhausted { return pages }
                let page = autoreleasepool { document.page(at: index)?.string ?? "" }
                length += page.utf8.count
                if length > budget.textLimit { budget.stop = "Reached the extraction limit for a single source."; return pages }
                pages.append(page)
            }
        } else if !source.isPDF, let string = String(data: data, encoding: .utf8) { pages = [string] }
        if let cached, let text = try? Codec.encode(pages), text.count <= 64 << 20 {
            try? FileManager.default.createDirectory(at: cached.deletingLastPathComponent(), withIntermediateDirectories: true)
            let value = Extract(pages: pages, checksum: (asset.utf8Data + text).digest)
            try? Codec.encode(value).write(to: cached, options: .atomic)
        }
        return pages
    }
}

private struct SearchBudget {
    let literal: Bool
    let start = ContinuousClock.now
    var assets = 0
    var text = 0
    var rows = 0
    var stop: String?
    var textLimit: Int { (literal ? 16 : 160) << 20 }
    var assetLimit: Int { literal ? max(0, (128 << 20) - assets) : 512 << 20 }

    var exhausted: Bool {
        mutating get {
            if stop != nil { return true }
            if literal && start.duration(to: .now) > .seconds(6) { stop = "Literal scan reached six seconds." }
            if text > textLimit || rows > 500_000 { stop = "Stopped at \(textLimit >> 20) MiB of text or 500,000 passages." }
            if Task.isCancelled { stop = "Search cancelled." }
            return stop != nil
        }
    }

    mutating func accept(_ value: String) -> Bool {
        if stop != nil { return false }
        text += value.utf8.count
        rows += 1
        return !exhausted
    }
}
