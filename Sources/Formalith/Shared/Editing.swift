import Foundation

extension Project {
    static func starter(_ language: Kind, title: String = "Notes") -> Project {
        switch language {
        case .manuscript:
            return newPaper(title: title)
        case .lean:
            let file = "import Mathlib.Basic.Real.Basic\n\ntheorem add_zero_example (x : ℝ) : x + 0 = x := by\n  simp\n"
            return Project(language: language, root: "Main.lean", files: ["Main.lean": .text(file)], declaration: "add_zero_example", proofTarget: "∀ x : ℝ, x + 0 = x")
        case .script:
            let file = "import sympy as sp\n\nx = sp.symbols('x')\nprint(sp.factor(x**4 - 1))\n"
            return Project(language: language, root: "experiment.py", files: ["experiment.py": .text(file)])
        case .sage:
            return Project(language: language, root: "experiment.sage", files: ["experiment.sage": .text("G = SymmetricGroup(3)\nprint(G.order())\n")])
        case .notebook:
            return Project(language: language, root: "experiment.ipynb", files: ["experiment.ipynb": .text(#"""
            {"cells":[{"cell_type":"markdown","id":"question","metadata":{},"source":["## Investigation\n","Factor $x^4 - 1$ over the rationals."]},{"cell_type":"code","id":"factor","metadata":{},"source":["import sympy as sp\n","x = sp.symbols('x')\n","sp.factor(x**4 - 1)"],"outputs":[],"execution_count":null}],"metadata":{"kernelspec":{"name":"python3","language":"python","display_name":"Python 3"}},"nbformat":4,"nbformat_minor":5}
            """#)])
        }
    }

    static func checkPath(_ path: String) throws {
        let pieces = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty, path.utf8.count < 1024, !path.contains("\\"),
              path.rangeOfCharacter(from: .controlCharacters) == nil,
              pieces.allSatisfy({ !$0.isEmpty && $0 != ".." && $0 != "." && !$0.hasPrefix(".") && $0.utf8.count < 240 && !$0.contains(":") })
        else { throw Problem.message("Choose a relative project filename without hidden directories or parent paths.") }
    }

    func validate() throws {
        guard files[root]?.text != nil else { throw Problem.message("The project needs a text entry file.") }
        var used = Set<String>()
        for path in files.keys.sorted() {
            try Self.checkPath(path)
            let canonical = path.precomposedStringWithCanonicalMapping.lowercased()
            guard used.insert(canonical).inserted else { throw Problem.message("Two paths name the same file, including \(path).") }
        }
        for path in used {
            var pieces = path.split(separator: "/")
            while pieces.count > 1 {
                pieces.removeLast()
                if used.contains(pieces.joined(separator: "/")) { throw Problem.message("A file also names a directory in \(path).") }
            }
        }
    }
}

extension Record {
    static func make(kind: Kind, title: String, goal: UUID? = nil, template: ProjectTemplate? = nil,
                     author: String = "", abstract: String = "", introduction: String = "") throws -> Record {
        let body: Content
        switch kind {
        case .subject: body = .subject(Subject())
        case .goal: body = .goal(Goal(parent: goal))
        case .source: body = .source(Source())
        case .note: body = .note(Note(originGoal: goal))
        case .exercise: body = .exercise(Exercise())
        case .conversation: body = .conversation(Dialogue())
        case .manuscript, .lean, .python, .sage, .notebook:
            guard let language = kind.projectLanguage, let choice = template ?? language.starters.first else {
                throw Problem.message("Choose a project template.")
            }
            body = .project(try choice.make(language, title: title, author: author, abstract: abstract, introduction: introduction))
        default: throw Problem.message("Create this record from its source.")
        }
        var item = Record(title: title, content: body)
        if let goal, kind != .goal, kind != .subject { item.goals = [goal] }
        return item
    }

    mutating func edit(text: String, file: String? = nil, block: UUID? = nil, author: String = "You") throws {
        switch content {
        case .note(var note):
            if let block {
                guard let index = note.blocks.firstIndex(where: { $0.id == block }) else {
                    throw Problem.message("That note section is no longer available.")
                }
                note.blocks[index].text = text
                note.blocks[index].author = author
            } else if note.blocks.count == 1 {
                note.blocks[0].text = text
                note.blocks[0].author = author
            } else {
                throw Problem.message("Specify the block ID to edit in this note.")
            }
            content = .note(note)
        case .project(var project):
            let path = file ?? project.root
            guard project.files[path]?.text != nil else { throw Problem.message("The selected text file is missing.") }
            project.files[path] = .text(text)
            content = .project(project)
        case .subject(var subject): subject.overview = text; content = .subject(subject)
        case .goal(var goal): goal.objective = text; content = .goal(goal)
        case .annotation(var mark): mark.idea = text; content = .annotation(mark)
        case .exercise(var value): value.prompt = text; content = .exercise(value)
        default: throw Problem.message("This record has no directly editable text.")
        }
    }

    func validate() throws {
        guard schema == 1, title.nonempty != nil, title.count < 2000 else {
            throw Problem.message("Enter a title and use a supported document format.")
        }
        guard Set(goals).count == goals.count, Set(subjects).count == subjects.count,
              !goals.contains(id), !subjects.contains(id), importance.values.allSatisfy((1...5).contains)
        else { throw Problem.message("Invalid filing or importance for \(title).") }
        func unique<T: Identifiable>(_ rows: [T]) throws {
            if Set(rows.map(\.id)).count != rows.count { throw Problem.message("Duplicate section in \(title).") }
        }
        switch content {
        case .goal(let goal):
            try unique(goal.path)
            for step in goal.path {
                if let list = step.assignments { try CourseReading.validate(list) }
                let extra = step.companions ?? []
                guard extra.count <= 3, Set(extra).count == extra.count, !extra.contains(where: { $0 == step.source }) else {
                    throw Problem.message("Choose up to three different companion readings for each step.")
                }
            }
            if goal.parent == id { throw Problem.message("A goal cannot contain itself.") }
        case .subject(let subject):
            if subject.parent == id { throw Problem.message("A subject cannot contain itself.") }
        case .note(let note):
            guard !note.blocks.isEmpty else { throw Problem.message("Keep at least one note section.") }
            if let sketch = note.sketch {
                guard sketch.preview.count == 64, sketch.drawing.count == 64, sketch.preview != sketch.drawing else {
                    throw Problem.message("A sketch requires both its editable strokes and a preview.")
                }
            }
            try unique(note.blocks)
            for block in note.blocks { try unique(block.premises) }
        case .project(let project):
            try project.validate()
            try unique(project.citations)
            try unique(project.remarks)
        case .source(let source):
            guard (0...1_000_000).contains(source.pages) else { throw Problem.message("Invalid page count.") }
            for (key, entry) in source.transcriptions ?? [:] {
                guard source.isPDF, let page = Int(key), String(page) == key, page > 0, page <= source.pages,
                      entry.original == source.original, entry.text.nonempty != nil, entry.text.utf8.count <= 262_144 else {
                    throw Problem.message("A transcription has no matching page in this edition.")
                }
            }
            if let links = source.editionLinks {
                try unique(links)
                for link in links {
                    let pages = link.candidates + [link.currentPage].compactMap { $0 }
                    guard source.isPDF, link.original.record == id, (link.original.page ?? 0) > 0,
                          link.original.sourceDigest?.count == 64, link.destination == source.original,
                          link.original.sourceDigest != link.destination, link.original.region == nil,
                          link.original.quote.isEmpty, link.comparison.nonempty != nil,
                          pages.allSatisfy({ $0 > 0 && $0 <= source.pages }) else {
                        throw Problem.message("This page comparison belongs to a different source or edition.")
                    }
                }
            }
            try unique(source.units)
            for unit in source.units where unit.first < 1 || unit.last < unit.first || unit.last > source.pages {
                throw Problem.message("The page range for \(unit.title) is outside this source.")
            }
        case .relation(let link):
            guard link.reason.nonempty != nil, link.from.record != link.to.record || link.from.block != link.to.block else {
                throw Problem.message("Link two different passages and describe their relationship.")
            }
        case .conversation(let chat):
            try unique(chat.turns)
            if chat.workspace == true, !goals.isEmpty || !subjects.isEmpty {
                throw Problem.message("Workspace chat stays at the top level. File a regular conversation in a subject or goal.")
            }
        case .exercise(let exercise): try unique(exercise.attempts)
        case .annotation(let mark):
            if let area = mark.passage.region {
                guard area.width > 0, area.height > 0, area.x >= 0, area.y >= 0,
                      area.width + area.x <= 1.001, area.height + area.y <= 1.001 else {
                    throw Problem.message("Select an area within one page.")
                }
            }
        default: break
        }
    }
}

extension Saved {
    func readingLocation(for ref: Reference) -> Reference? {
        guard id == ref.record, let source = record.content.source, let page = ref.page,
              page > 0, source.original != nil else { return nil }
        if source.original == ref.sourceDigest, page <= source.readingPages {
            let unit = source.units.first { $0.id == ref.unit && $0.first <= page && page <= $0.last }
            return reference(page: page, unit: unit?.id, quote: ref.quote, region: ref.region)
        }
        guard let move = source.link(for: ref), let number = move.currentPage else { return nil }
        let unit = source.uniqueUnit(on: number)
        return reference(page: number, unit: unit?.id, quote: move.matched ? ref.quote : "",
                         region: move.matched ? ref.region : nil)
    }

    func contains(_ ref: Reference) -> Bool {
        guard id == ref.record, revision == ref.revision else { return false }
        if let page = ref.page {
            guard let source = record.content.source, page > 0, page <= source.readingPages,
                  ref.sourceDigest == nil || source.original == ref.sourceDigest else { return false }
        }
        if let id = ref.unit {
            guard let unit = record.content.source?.units.first(where: { $0.id == id }) else { return false }
            if let page = ref.page, page < unit.first || page > unit.last { return false }
        }
        if let file = ref.file {
            guard let value = record.content.project?.files[file] else { return false }
            if let line = ref.line, line < 1 || line > (value.text?.components(separatedBy: "\n").count ?? 0) { return false }
        } else if ref.line != nil { return false }
        if let block = ref.block {
            return record.content.note?.blocks.contains(where: { $0.id == block }) == true ||
                   record.content.conversation?.turns.contains(where: { $0.id == block }) == true ||
                   record.content.exercise?.attempts.contains(where: { $0.id == block }) == true ||
                   record.content.goal?.path.contains(where: { $0.id == block }) == true
        }
        return true
    }

    func readingAnchor(_ ref: Reference) -> Reference {
        guard ref.record == id, ref.quote.isEmpty, ref.region == nil,
              let unit = record.content.source?.units.first(where: { $0.id == ref.unit && $0.first == ref.page }),
              let heading = unit.heading else { return ref }
        var destination = ref
        destination.quote = heading
        return destination
    }

    func caption(for ref: Reference) -> String {
        var detail = ref.locator.nonempty
        if let block = ref.block {
            if let sections = record.content.note?.blocks, let index = sections.firstIndex(where: { $0.id == block }) {
                let role = sections[index].role
                if role != .code, let statement = try? NamedStatement.unique(in: sections[index].text, matching: ref.quote) {
                    detail = statement.name == title ? nil : statement.name
                } else {
                    detail = role.rawValue
                    if sections.lazy.filter({ $0.role == role }).count > 1 { detail = role.rawValue + " · §" + String(index + 1) }
                }
            } else if let question = record.content.conversation?.turns.first(where: { $0.id == block })?.question {
                detail = question.clipped(56)
            } else if let step = record.content.goal?.path.first(where: { $0.id == block }) {
                detail = step.displayTitle
            } else if record.content.exercise != nil { detail = "Attempt" }
        } else if let unit = record.content.source?.units.first(where: { $0.id == ref.unit }) {
            detail = [detail, unit.title].compactMap { $0 }.joined(separator: " · ")
        }
        return [title, detail].compactMap { $0 }.joined(separator: " · ")
    }

    func reference(block: UUID? = nil, page: Int? = nil, unit: UUID? = nil, file: String? = nil,
                   line: Int? = nil, quote: String = "", region: SelectionRegion? = nil) -> Reference {
        var ref = Reference(record: id, revision: revision, block: block, page: page, unit: unit,
                  file: file, line: line, quote: quote, region: region)
        if case .source(let source) = record.content {
            ref.sourceDigest = source.original
            ref.sourceTitle = title
            if let page { ref.printedPage = source.printedPages?[String(page)] }
        }
        return ref
    }
}

extension Source {
    func bibtex(title: String, key: String) -> String {
        func field(_ text: String) -> String {
            text.map { c -> String in
                if "\\{}%&#_$".contains(c) { return "\\" + String(c) }
                return String(c)
            }.joined()
        }
        let type = type == .textbook ? "book" : type == .paper && !publisher.isEmpty ? "article" : "misc"
        var rows = [("title", title), ("author", authors), ("year", year), ("edition", edition),
                    (type == "article" ? "journal" : "publisher", publisher), ("doi", doi), ("url", url)]
        rows.removeAll { $0.1.trimmed.isEmpty }
        return "@\(type){\(key),\n" + rows.map { "  \($0.0) = {\(field($0.1))}" }.joined(separator: ",\n") + "\n}\n"
    }

    func key(for record: Record) -> String {
        let stem = (citationKey.nonempty ?? (authors.split(separator: " ").first.map(String.init) ?? "ref") + year)
        let clean = stem.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        return (clean.nonempty ?? "ref") + "-" + record.id.uuidString.prefix(6).lowercased()
    }
}

extension Project {
    func managedBibliography(for key: String, entry: String) -> String? {
        var location: String?
        let label = NSRegularExpression.escapedPattern(for: key)
        guard let pattern = try? NSRegularExpression(pattern: #"(?i)@\w+\s*[{(]\s*"# + label + #"\s*,"#) else { return nil }
        for (file, value) in files where file.lowercased().hasSuffix(".bib") {
            guard let text = value.text else { continue }
            let count = pattern.numberOfMatches(in: text, range: NSRange(location: 0, length: text.utf16.count))
            guard count > 0 else { continue }
            guard location == nil, count == 1, let range = text.range(of: entry, options: .literal),
                  range.lowerBound == text.startIndex || text[text.index(before: range.lowerBound)] == "\n" else { return nil }
            location = file
        }
        return location
    }
}

extension LibraryState {
    func readingLocation(_ ref: Reference) -> Reference? {
        guard available(ref), waiting[ref.record] == nil, conflicts[ref.record] == nil,
              let item = current[ref.record], !item.record.archived else { return nil }
        return item.readingLocation(for: ref)
    }
}
