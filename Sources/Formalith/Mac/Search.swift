import Foundation
import PDFKit

struct Passage: Codable, Identifiable, Sendable {
    var title: String
    var text: String
    var reference: Reference
    var id: Reference { reference }
}

struct SearchResults: Codable, Sendable {
    var passages: [Passage] = []
    var unavailable: [String] = []
    var generation: String?
    var count = 0
    var engine: String
}

enum PassageSearch {
    private struct Response: Decodable {
        struct Hit: Decodable { let position: Int }
        var count: Int
        var generation: String
        var hits: [Hit]
    }

    static func run(_ query: String, library: Library, entries: [Saved], literal: Bool,
                    progress: @Sendable (String) -> Void = { _ in }) throws -> SearchResults {
        guard !query.trimmed.isEmpty else { return SearchResults(engine: "Titles") }
        return try SearchCache(library).withIndex { folder in
            try search(query, library: library, entries: entries, literal: literal, folder: folder, progress: progress)
        }
    }

    private static func search(_ query: String, library: Library, entries: [Saved], literal: Bool, folder: URL,
                               progress: @Sendable (String) -> Void) throws -> SearchResults {
        var result = SearchResults(engine: literal ? "Literal scan" : "Tantivy")
        let cache = folder.appendingPathComponent("search-v1")
        var batch: [Passage] = []
        for entry in entries.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            try Task.checkCancellation()
            let rows = try passages(entry, library: library, folder: folder, unavailable: &result.unavailable)
            batch.append(contentsOf: rows)
        }
        result.count = batch.count
        if literal {
            for row in batch where row.text.contains(query) || row.title.contains(query) {
                result.passages.append(snippet(row, query: query))
                if result.passages.count == 100 { break }
            }
            return result
        }
        guard let helper = Device.search else { throw Problem.message("Passage search is unavailable. Use a literal scan or reinstall the search helper.") }
        let bytes = try Codec.encode(batch)
        let hash = bytes.digest
        result.generation = hash
        let location = cache.appendingPathComponent(hash)
        let manager = FileManager.default
        for attempt in 0...1 {
            try Task.checkCancellation()
            do {
                if !manager.fileExists(atPath: location.path) {
                    progress("Indexing \(batch.count) passages")
                    let built = try execute(helper, mode: "index", cache: cache, generation: hash, input: bytes)
                    guard built.count == batch.count, built.generation == hash else {
                        throw Problem.message("The new index is incomplete.")
                    }
                }
                try Task.checkCancellation()
                progress("Searching saved passages")
                let response = try execute(helper, mode: "query", cache: cache, generation: hash, input: query.utf8Data)
                guard response.generation == hash, response.count == batch.count,
                      response.hits.allSatisfy({ batch.indices.contains($0.position) }) else {
                    throw Problem.message("Search returned a mismatched revision.")
                }
                try? manager.setAttributes([.modificationDate: Date()], ofItemAtPath: location.path)
                result.passages = response.hits.map { snippet(batch[$0.position], query: query) }
                return result
            } catch {
                if attempt == 1 { throw error }
                progress("Restarting passage search")
                if manager.fileExists(atPath: location.path) {
                    let quarantine = cache.appendingPathComponent(".invalid-\(UUID())")
                    try? manager.moveItem(at: location, to: quarantine)
                }
            }
        }
        throw Problem.message("Passage search is unavailable.")
    }

    private static func passages(_ item: Saved, library: Library, folder: URL, unavailable: inout [String]) throws -> [Passage] {
        var rows: [Passage] = []
        func append(_ text: String, _ reference: Reference) {
            if !text.trimmed.isEmpty { rows.append(Passage(title: item.title, text: text, reference: reference)) }
        }
        switch item.record.content {
        case .source(let source):
            append(item.record.text, item.ref)
            guard let asset = source.original else { unavailable.append(item.title); break }
            let cached = folder.appendingPathComponent("extract-v1/\(asset).json")
            var pages: [String]
            if let file = try? Data(contentsOf: cached), let saved = try? Codec.decode([String].self, file) {
                pages = saved
            } else {
                let bytes = try library.vault.data(asset)
                if source.isPDF, let document = PDFDocument(data: bytes) {
                    pages = []
                    for index in 0..<document.pageCount {
                        try Task.checkCancellation()
                        pages.append(autoreleasepool { document.page(at: index)?.string ?? "" })
                    }
                } else if let string = String(data: bytes, encoding: .utf8) { pages = [string] }
                else { pages = [] }
                try? FileManager.default.createDirectory(at: cached.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? Codec.encode(pages).write(to: cached, options: .atomic)
            }
            let missing = pages.filter { $0.trimmed.isEmpty }.count
            if pages.isEmpty || missing > 0 { unavailable.append("\(item.title) · \(max(1, missing)) pages without text") }
            for (index, page) in pages.enumerated() {
                append(page, item.reference(page: index + 1))
            }
        case .note(let note):
            for block in note.blocks { append(block.text, item.reference(block: block.id)) }
        case .project(let project):
            for name in project.files.keys.sorted() {
                guard let value = project.files[name]?.text else { continue }
                for (line, text) in value.components(separatedBy: "\n").enumerated() {
                    append(text, item.reference(file: name, line: line + 1))
                }
            }
        case .conversation(let chat):
            for turn in chat.turns { append(turn.question + "\n" + turn.answer, item.reference(block: turn.id)) }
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
        row.reference.quote = String(text[start...].prefix(225))
        row.text = row.reference.quote.replacingOccurrences(of: "\n", with: " ")
        return row
    }

    private static func execute(_ executable: URL, mode: String, cache: URL, generation: String, input: Data) throws -> Response {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let inputURL = directory.appendingPathComponent("batch")
        try input.write(to: inputURL)
        let handle = try FileHandle(forReadingFrom: inputURL)
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = executable
        process.arguments = [mode, cache.path, generation]
        process.standardInput = handle
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        guard finished.wait(timeout: .now() + (mode == "index" ? 90 : 12)) == .success else {
            process.terminate()
            throw Problem.message("Passage search timed out.")
        }
        guard process.terminationStatus == 0 else {
            throw Problem.message("Cannot search this phrase. Check the quotes, retry or use a literal scan.")
        }
        return try Codec.decode(Response.self, output.fileHandleForReading.readDataToEndOfFile())
    }
}
