import Foundation
import PDFKit
import ZIPFoundation

struct Transfer: Sendable {
    let library: Library
    private let maxSize = 300 * 1024 * 1024
    private let maxEntries = 3000

    func intake(_ url: URL, goal: UUID?, kind: Source.Kind? = nil, root: String? = nil) throws -> [Record] {
        let ext = url.pathExtension.lowercased()
        let directory = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        if kind == nil && (directory || ext == "zip" || Self.language(ext) != nil) {
            let files = try readFiles(url)
            if files[RunBundle.filename] != nil { return [try importRun(files, goal: goal)] }
            let project = try project(files: files, root: root)
            let title = directory ? url.lastPathComponent : url.deletingPathExtension().lastPathComponent
            return [Record(title: title, content: .project(project), goals: goal.map { [$0] } ?? [])]
        }
        return try Catalog.importFile(url, into: library.vault, kind: kind).map { value in
            var record = value
            if let goal { record.goals = [goal] }
            return record
        }
    }

    static func language(_ ext: String) -> Project.Kind? {
        switch ext.lowercased() {
        case "tex", "ltx": return .manuscript
        case "py": return .script
        case "ipynb": return .notebook
        case "lean": return .lean
        case "sage": return .sage
        default: return nil
        }
    }

    func project(files: [String: FileValue], root: String? = nil) throws -> Project {
        func rank(_ path: String) -> Int {
            let name = (path as NSString).lastPathComponent.lowercased()
            if ["main.tex", "main.lean", "main.py", "main.sage", "main.ipynb"].contains(name) { return 4 }
            if files[path]?.text?.contains("\\documentclass") == true { return 3 }
            return path.contains("/") ? 1 : 2
        }
        let eligible = files.keys.filter { Self.language(($0 as NSString).pathExtension) != nil && files[$0]?.text != nil }
        let entry = root ?? eligible.sorted { rank($0) == rank($1) ? $0 < $1 : rank($0) > rank($1) }.first
        guard let entry, let language = Self.language((entry as NSString).pathExtension), let text = files[entry]?.text else {
            throw Problem.message("Choose a folder with a UTF-8 .tex, .lean, .py, .sage or .ipynb entry file.")
        }
        if language == .notebook { _ = try NotebookDocument(text) }
        let project = Project(language: language, root: entry, files: files)
        try project.validate()
        return project
    }

    func readFiles(_ url: URL) throws -> [String: FileValue] {
        try readBytes(url).reduce(into: [:]) { files, part in
            files[part.key] = try library.readFile(part.value, name: part.key)
        }
    }

    func readBytes(_ url: URL) throws -> [String: Data] {
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isDirectoryKey, .isRegularFileKey, .fileSizeKey]
        let info = try url.resourceValues(forKeys: keys)
        guard info.isSymbolicLink != true else { throw Problem.message("Choose the original file or folder.") }
        if info.isDirectory != true && url.pathExtension.lowercased() == "zip" {
            return try readArchive(Archive(url: url, accessMode: .read))
        }
        var files: [String: Data] = [:]
        var remaining = maxSize
        func collect(_ current: URL, relative: String, depth: Int) throws {
            try Task.checkCancellation()
            let info = try current.resourceValues(forKeys: keys)
            guard depth < 32, info.isSymbolicLink != true else { throw Problem.message("Too many nested folders or a symbolic link at \(relative).") }
            if info.isDirectory == true {
                let entries = try FileManager.default.contentsOfDirectory(at: current, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
                if entries.contains(where: { $0.lastPathComponent == "workspace.json" }) {
                    throw Problem.message("Select just a project folder. Use Open Workspace to load a complete workspace.")
                }
                for child in entries {
                    let name = child.lastPathComponent
                    try collect(child, relative: relative.isEmpty ? name : relative + "/" + name, depth: depth + 1)
                }
            } else {
                try Project.checkPath(relative)
                guard info.isRegularFile == true, let size = info.fileSize, size <= remaining, files.count < maxEntries else {
                    throw Problem.message("Import regular files only, up to 3,000 files and 300 MB per project.")
                }
                let data = try Data(contentsOf: current)
                guard data.count == size else { throw Problem.message("\(relative) changed during import. Retry.") }
                remaining -= size
                files[relative] = data
            }
        }
        try collect(url, relative: info.isDirectory == true ? "" : url.lastPathComponent, depth: 0)
        return files
    }

    private func readArchive(_ archive: Archive) throws -> [String: Data] {
        var files: [String: Data] = [:]
        var remaining = maxSize
        var seen = Set<String>()
        for entry in archive {
            try Task.checkCancellation()
            let name = entry.path
            if entry.type == .directory || name.hasPrefix("__MACOSX/") || (name as NSString).lastPathComponent == ".DS_Store" { continue }
            try Project.checkPath(name)
            guard entry.type == .file, files.count < maxEntries, entry.uncompressedSize <= UInt64(remaining),
                  seen.insert(name.lowercased()).inserted else { throw Problem.message("Unsupported, duplicate or oversized ZIP entry \(name).") }
            var data = Data()
            let checksum = try archive.extract(entry) { part in
                try Task.checkCancellation()
                guard part.count <= remaining else { throw Problem.message("The extracted project exceeds 300 MB.") }
                remaining -= part.count
                data.append(part)
            }
            guard checksum == entry.checksum, UInt64(data.count) == entry.uncompressedSize else {
                throw Problem.message("Incomplete ZIP entry \(name).")
            }
            files[name] = data
        }
        return files
    }

    static func filename(_ title: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_"))
        let parts = title.components(separatedBy: allowed.inverted).compactMap(\.nonempty)
        return parts.joined(separator: "-").prefix(80).description.nonempty ?? "Formalith"
    }

    func archive(_ project: Project) throws -> Data {
        let archive = try Archive(accessMode: .create)
        let files = try library.files(project)
        for name in files.keys.sorted() {
            guard let data = files[name] else { continue }
            try archive.addEntry(with: name, type: .file, uncompressedSize: Int64(data.count), compressionMethod: .deflate) { offset, length in
                let start = Int(offset)
                return data.subdata(in: start..<min(start + length, data.count))
            }
        }
        guard let bytes = archive.data else { throw Problem.message("Couldn’t finish the project archive.") }
        return bytes
    }

    func contents(_ item: Saved, mode: ExportMode) throws -> [String: Data] {
        let record = item.record
        let stem = Self.filename(item.title)
        if mode == .json { return [stem + ".json": try Codec.encode(record, pretty: true)] }
        switch record.content {
        case .source(let source):
            if mode == .bib || mode == .ris || source.original == nil {
                return [stem + (mode == .ris ? ".ris" : ".bib"): try Catalog.export([record], as: mode == .ris ? .ris : .bibtex)]
            }
            guard let asset = source.original else { throw Problem.message("Attach a local copy first.") }
            return [try Catalog.exportFilename(for: record): try library.vault.data(asset)]
        case .project(let project):
            if mode == .overleaf { return [stem + ".zip": try archive(project)] }
            if mode == .pdf || mode == .reviewPDF {
                guard let run = try library.read().results(for: item.id).first(where: {
                    $0.1.input?.revision == item.revision && $0.1.state == .completed && $0.1.files["manuscript.pdf"] != nil
                })?.1, let digest = run.files["manuscript.pdf"] else {
                    throw Problem.message("Build this revision successfully before exporting its PDF.")
                }
                let pdf = try library.vault.data(digest)
                if mode == .pdf { return [stem + ".pdf": pdf] }
                return [stem + "-review.pdf": try reviewCopy(pdf: pdf, project: project)]
            }
            return try library.files(project)
        case .result(let run):
            var files = try run.files.mapValues(library.vault.data)
            files["formalith-result.txt"] = "\(run.action) · \(run.state.rawValue)\n\(run.environment)\n\n\(run.source)\n\n\(run.output)\n\(run.diagnostics)".utf8Data
            return files
        case .conversation(let chat):
            let text = chat.turns.map { "## \($0.question)\n\n\($0.answer)\n\n_\($0.provider) · \($0.status.rawValue)_" }.joined(separator: "\n\n")
            return [stem + ".md": "# \(item.title)\n\n\(text)".utf8Data]
        case .note(let note):
            let text = note.blocks.map { block in
                let citations = block.citations.map { "\($0.record) @ \($0.revision) \($0.locator)" }
                return ([block.markdown] + citations.map { "> " + $0 }).joined(separator: "\n\n")
            }.joined(separator: "\n\n")
            return [stem + ".md": "# \(item.title)\n\n\(text)\n".utf8Data]
        default: return [stem + ".md": "# \(item.title)\n\n\(record.text)\n".utf8Data]
        }
    }

    func export(_ item: Saved, to url: URL, mode: ExportMode = .original, inputs: Set<String>? = nil) throws -> [String] {
        let files = try mode == .bundle ? runFiles(item, including: inputs) : contents(item, mode: mode)
        let manager = FileManager.default
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath()
        guard !manager.fileExists(atPath: url.path) else { throw Problem.message("Choose a new folder name. Existing files are left untouched.") }
        let stage = parent.appendingPathComponent(".formalith-export-\(UUID())", isDirectory: true)
        try manager.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: stage) }
        for (name, data) in files {
            try Project.checkPath(name)
            let output = stage.appendingPathComponent(name)
            try manager.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: output, options: .withoutOverwriting)
        }
        try manager.moveItem(at: stage, to: url)
        return files.keys.sorted()
    }

    private func reviewCopy(pdf: Data, project: Project) throws -> Data {
        guard let document = PDFDocument(data: pdf), let page = document.page(at: 0) else { throw Problem.message("Cannot read the rendered PDF.") }
        var pageIndex = 0
        var offset = 0
        for remark in project.remarks where !remark.resolved {
            let selection = remark.quote.nonempty.flatMap { document.findString($0, fromSelection: nil, withOptions: .caseInsensitive) }
            let target = selection?.pages.first ?? document.page(at: pageIndex) ?? page
            let bounds = target.bounds(for: .cropBox)
            let anchor = selection?.bounds(for: target) ?? CGRect(x: bounds.minX + 8, y: bounds.maxY - 30 - CGFloat(offset) * 24, width: 20, height: 20)
            if selection == nil {
                offset += 1
                if CGFloat(offset) * 24 > bounds.height - 50 { offset = 0; pageIndex = (pageIndex + 1) % document.pageCount }
            }
            let mark = PDFAnnotation(bounds: CGRect(x: anchor.minX, y: anchor.minY, width: 18, height: 18), forType: .text, withProperties: nil)
            mark.contents = "\(remark.file) · line \(remark.line)\n\(remark.text)"
            mark.userName = "Formalith"
            mark.color = .systemOrange
            target.addAnnotation(mark)
        }
        guard let data = document.dataRepresentation() else { throw Problem.message("Couldn’t write the review PDF.") }
        return data
    }
}

enum ExportMode: String, CaseIterable, Identifiable {
    case original, json, bib, ris, pdf, reviewPDF, overleaf, bundle
    var id: String { rawValue }
    func label(_ item: Saved) -> String {
        switch self {
        case .original:
            switch item.record.content {
            case .project: return "Clean project files"
            case .result: return "Output and artifacts"
            case .source(let source): return source.original == nil ? "Bibliography" : "Original file"
            default: return "Markdown"
            }
        case .json: return "Structured JSON"
        case .bib: return "BibTeX"
        case .ris: return "RIS"
        case .pdf: return "Clean PDF"
        case .reviewPDF: return "PDF with review comments"
        case .overleaf: return "Overleaf project ZIP"
        case .bundle: return "Portable run with inputs and outputs"
        }
    }

    static func available(for item: Saved) -> [Self] {
        if item.kind == .manuscript { return [.original, .overleaf, .pdf, .reviewPDF, .json] }
        if item.kind == .source { return [.original, .bib, .ris, .json] }
        if case .result(let run) = item.record.content, run.input != nil { return [.original, .bundle, .json] }
        return [.original, .json]
    }
}
