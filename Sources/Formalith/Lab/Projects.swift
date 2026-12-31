import Foundation

extension Project {
    mutating func move(_ path: String, to name: String) throws {
        try Self.checkPath(name)
        guard path != name, files[name] == nil, let value = files.removeValue(forKey: path) else {
            throw Problem.message("Choose an unused destination for this file.")
        }
        files[name] = value
        if root == path { root = name }
        for index in remarks.indices where remarks[index].file == path { remarks[index].file = name }
        try validate()
    }

    mutating func addText(_ name: String, content: String = "") throws {
        try Self.checkPath(name)
        guard files[name] == nil else { throw Problem.message("This file already exists.") }
        files[name] = .text(content)
        try validate()
    }

    mutating func insertCitation(_ source: Saved, in file: String, range: NSRange, id: UUID = UUID()) throws -> (key: String, cursor: Int) {
        guard ["tex", "ltx"].contains((file as NSString).pathExtension.lowercased()),
              var original = files[file]?.text, range.location >= 0, range.location <= original.utf16.count,
              range.length >= 0, range.length <= original.utf16.count - range.location,
              let start = String.Index(String.Index(utf16Offset: range.location, in: original), within: original),
              let end = String.Index(String.Index(utf16Offset: NSMaxRange(range), in: original), within: original) else {
            throw Problem.message("Choose a cursor position in the current TeX source.")
        }
        var draft = self
        let bookmark = UUID().uuidString
        original.replaceSubrange(start..<end, with: bookmark)
        draft.files[file] = .text(original)
        let key = try draft.cite(source, id: id)
        guard var changed = draft.files[file]?.text, let anchor = changed.range(of: bookmark) else {
            throw Problem.message("Place the cursor inside the document body.")
        }
        let insertion = "\\cite{\(key)}"
        let cursor = changed[..<anchor.lowerBound].utf16.count + insertion.utf16.count
        changed.replaceSubrange(anchor, with: insertion)
        draft.files[file] = .text(changed)
        try draft.validate()
        self = draft
        return (key, cursor)
    }

    mutating func cite(_ item: Saved, id: UUID = UUID()) throws -> String {
        guard language == .manuscript, let source = item.record.content.source,
              var main = files[root]?.text else { throw Problem.message("Choose a source and a LaTeX project.") }
        if let existing = citations.first(where: { $0.current == item.ref }) {
            return existing.key
        }
        let mainURL = root as NSString
        let directory = mainURL.deletingLastPathComponent
        let relative = directory.isEmpty ? "" : directory + "/"
        let keyBase = source.key(for: item.record)
        let biblatex = main.contains("\\addbibresource") || main.contains("{biblatex}")
        let command = biblatex ? "\\addbibresource{" : "\\bibliography{"
        var destination = "references.bib"
        if let range = main.range(of: command), let end = main[range.upperBound...].firstIndex(of: "}") {
            let resources = main[range.upperBound..<end].split(separator: ",")
            if let resource = resources.first {
                let file = String(resource).trimmed
                destination = file.hasSuffix(".bib") ? file : file + ".bib"
            }
        } else if biblatex {
            guard let body = main.range(of: "\\begin{document}") else { throw Problem.message("Add a document body before inserting references.") }
            main.insert(contentsOf: "\\addbibresource{references.bib}\n", at: body.lowerBound)
            if !main.contains("\\printbibliography"), let end = main.range(of: "\\end{document}") {
                main.insert(contentsOf: "\n\\printbibliography\n", at: end.lowerBound)
            }
        } else if let end = main.range(of: "\\end{document}") {
            let bibliography: String
            if main.contains(#/\\documentclass(?:\[[^\]]+\])?\{IEEEtran\}/#) { bibliography = "IEEEtran" }
            else if main.contains(#/\\documentclass(?:\[[^\]]+\])?\{elsarticle\}/#) { bibliography = "elsarticle-num" }
            else if main.contains(#/\\documentclass(?:\[[^\]]+\])?\{amsart\}/#) { bibliography = "amsplain" }
            else { bibliography = "plain" }
            let style = main.contains("\\bibliographystyle{") ? "" : "\\bibliographystyle{\(bibliography)}\n"
            main.insert(contentsOf: "\n\(style)\\bibliography{references}\n", at: end.lowerBound)
        } else { throw Problem.message("Add a bibliography to the root file first.") }
        let path = relative + destination
        try Self.checkPath(path)
        if files[path] != nil && files[path]?.text == nil { throw Problem.message("The bibliography isn’t a text file.") }
        var text = files[path]?.text ?? ""
        var key = keyBase
        var suffix = 2
        while text.contains("{\(key),") || citations.contains(where: { $0.key == key }) {
            key = keyBase + "-\(suffix)"
            suffix += 1
        }
        if !text.isEmpty { text += "\n" }
        text += source.bibtex(title: item.title, key: key)
        files[path] = .text(text)
        files[root] = .text(main)
        citations.append(Citation(id: id, source: item.ref, key: key))
        try validate()
        return key
    }

    var symbols: [String] {
        var result = citations.map(\.key)
        guard let pattern = try? NSRegularExpression(pattern: #"\\label\{([^}\n]+)\}|@[A-Za-z]+\{\s*([^,\n]+),"#) else { return result }
        for path in files.keys.sorted() where path.hasSuffix(".tex") || path.hasSuffix(".bib") {
            guard let text = files[path]?.text else { continue }
            for match in pattern.matches(in: text, range: NSRange(location: 0, length: text.utf16.count)) {
                for i in 1..<match.numberOfRanges {
                    if let range = Range(match.range(at: i), in: text) { result.append(String(text[range])) }
                }
            }
        }
        return Array(Set(result)).sorted()
    }
}

struct ProjectReturn: Sendable {
    struct Change: Identifiable, Sendable {
        var path: String
        var base: FileValue?
        var local: FileValue?
        var incoming: FileValue?
        var id: String { path }
        var conflict: Bool { local != base && local != incoming }
        var choice: Choice?
        var custom: String?
    }
    enum Choice: String, CaseIterable, Sendable { case local = "Keep local", incoming = "Use incoming", custom = "Combine" }
    let original: Saved
    let base: Saved
    var changes: [Change]
    var resolved: Bool { changes.allSatisfy { $0.choice != nil } }

    init(original: Saved, base: Saved, incoming: [String: FileValue]) throws {
        guard original.id == base.id, let here = original.record.content.project,
              let earlier = base.record.content.project else { throw Problem.message("Choose a base revision of this project.") }
        self.original = original
        self.base = base
        let paths = Set(earlier.files.keys).union(incoming.keys).sorted()
        changes = paths.compactMap { path in
            let before = earlier.files[path], now = here.files[path], other = incoming[path]
            if other == before || now == other { return nil }
            var change = Change(path: path, base: before, local: now, incoming: other, choice: before == now ? .incoming : nil)
            if change.conflict, let old = before?.text, let mine = now?.text, let theirs = other?.text,
               let combined = Self.combineSeparateLines(old, mine, theirs) {
                change.choice = .custom
                change.custom = combined
            }
            return change
        }
    }

    static func combineSeparateLines(_ base: String, _ local: String, _ other: String) -> String? {
        let lines = base.components(separatedBy: "\n")
        func change(_ value: String) -> (Range<Int>, ArraySlice<String>) {
            let new = value.components(separatedBy: "\n")
            let first = zip(lines, new).prefix { $0 == $1 }.count
            let suffix = zip(lines.dropFirst(first).reversed(), new.dropFirst(first).reversed()).prefix { $0 == $1 }.count
            return (first..<(lines.count - suffix), new[first..<(new.count - suffix)])
        }
        let edits = [change(local), change(other)].sorted { $0.0.lowerBound > $1.0.lowerBound }
        guard edits[1].0.upperBound < edits[0].0.lowerBound else { return nil }
        var combined = lines
        for (range, text) in edits { combined.replaceSubrange(range, with: text) }
        return combined.joined(separator: "\n")
    }

    func combined() throws -> Record {
        guard resolved, var project = original.record.content.project else { throw Problem.message("Choose a resolution for each changed file.") }
        for change in changes {
            switch change.choice {
            case .incoming: project.files[change.path] = change.incoming
            case .custom: project.files[change.path] = .text(change.custom ?? change.local?.text ?? "")
            case .local: break
            case .none: throw Problem.message("An unresolved file remains.")
            }
        }
        try project.validate()
        var record = original.record
        record.content = .project(project)
        return record
    }
}

extension Library {
    func develop(_ item: Saved, as kind: Project.Kind, id: UUID = UUID()) throws -> Record {
        if kind == .manuscript {
            guard case .note(let note) = item.record.content else { throw Problem.message("Choose a note to make a handout.") }
            let renderer = try Handout()
            let body = try renderer.render(note, in: read())
            var project = Project.manuscript(formattedTitle: renderer.title(item.title), body: body)
            project.basis = item.ref
            return Record(id: id, title: item.title + " · Handout", content: .project(project),
                          goals: item.record.goals, subjects: item.record.subjects)
        }
        guard case .result(let result) = item.record.content, result.action == "Calculation", result.state == .completed,
              let digest = result.files["calculation.py"], let code = String(data: try vault.data(digest), encoding: .utf8),
              kind == .script || kind == .notebook else {
            throw Problem.message("Choose a completed calculation and either Python or a notebook.")
        }
        var project = Project.starter(kind)
        project.basis = item.ref
        if kind == .notebook {
            var book = try NotebookDocument(project.files[project.root]?.text ?? "")
            book.update(0, source: "## Calculation\n\n" + result.source, type: .markdown)
            book.update(1, source: code, type: .code)
            project.files[project.root] = .text(String(decoding: try book.data(), as: UTF8.self))
        } else { project.files[project.root] = .text(code) }
        return Record(id: id, title: item.title + " · " + kind.rawValue, content: .project(project), goals: item.record.goals)
    }
}
