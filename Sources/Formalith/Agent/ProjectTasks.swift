import Foundation
import Providers
import Engines

extension ProviderJSON {
    func requiredValue(_ name: String) throws -> String {
        guard let text = self[name].string, text.nonempty != nil, text.utf8.count <= 200_000 else {
            throw Problem.message("Expected a value for \(name).")
        }
        return text
    }

    func recordID(_ name: String = "record") throws -> UUID {
        guard let id = UUID(uuidString: try requiredValue(name)) else { throw Problem.message("Expected a record UUID.") }
        return id
    }
}

extension Project {
    static let paperInstructions = #"""
    Create an editable project. Lean needs a named declaration and a closed target type.
    For LaTeX provide a title, an abstract and the body in text. State the problem, method and result in the abstract.
    Start with \section{Introduction}. Explain the motivating example and state assumptions before the general result.
    Keep the learner’s notation and requested depth. Define terms where used. Split longer proofs at their logical steps.
    Use definition, theorem, lemma, proposition, corollary, example and proof environments. Give each result and referenced equation a \label.
    Write \namedref{Lemma}{lem:key}, \eqref{eq:key} and \ref{sec:key} for links. Put exact evidence keys such as [[R1]] beside the supported prose, including notes. Formalith converts them into numbered PDF links and references automatically.
    When stating a numbered result from a note block, put [[R1:statement]] on its own line in the body. Substitute its evidence key. Formalith inserts the exact statement without its proof. For PDFs use a normal citation.
    Check definitions, order of operations and each implication. Do not silently switch conventions.
    Formalith provides title, contents, numbering and layout. Edit sections/abstract.tex and sections/introduction.tex.
    Do not supply document wrappers, layout commands, manual numbering, invented credits or bibliography entries.
    """#

    static func generatedPaper(formattedTitle: String, abstract: String, body: String) throws -> Project {
        let invalid = #/\\(?:documentclass|usepackage|maketitle|title|author|date|pagestyle|thispagestyle|geometry|newgeometry|tableofcontents|hypersetup|bibliographystyle|bibliography)\b|\\(?:begin|end)\s*\{(?:document|abstract|titlepage|thebibliography)\}|\[\[[A-Z]\d[^\]\n]{0,60}\]\]/#
        guard !abstract.contains(invalid), !body.contains(invalid) else {
            throw Problem.message("Supply the abstract and LaTeX body separately. Formalith adds title, contents and layout. Use exact evidence keys inside the body.")
        }
        guard let summary = abstract.nonempty, summary.count <= 1800, !summary.contains(#/\\(?:sub)*section\b/#) else {
            throw Problem.message("Provide a short abstract of at most 1,800 characters, without headings.")
        }
        guard let text = body.nonempty else { throw Problem.message("Include the paper body in text.") }
        try PaperDraft.validate(abstract: summary, body: text)
        return manuscript(formattedTitle: formattedTitle, abstract: summary, body: text)
    }
}

extension WorkspaceTools {
    func projectTask(_ tool: String, input: ProviderJSON, reason: String) async throws -> String {
        if tool == "create_project" { return try await createProject(input, reason: reason) }
        let item = try await read(input.recordID(), reason: reason)
        guard var project = item.record.content.project, try input.requiredValue("revision") == item.revision else {
            throw Problem.message("Read the current project revision before continuing.")
        }
        let owned = createdProjects.contains(item.id)
        let selected = context.selection?.record == item.id && context.selection?.revision == item.revision
        let editable = owned || (selected && [.edit, .formalize].contains(mode))
        switch tool {
        case "add_file":
            let path = try input.requiredValue("file")
            try project.addText(path, content: input.requiredValue("text"))
            try await require("Add file", item: item, path: path, reason: reason, covered: editable)
            var record = item.record
            record.content = .project(project)
            return try await describe(publish(record, target: item.reference(file: path), reason: reason, role: "file"))
        case "cite_source":
            let sourceID = try input.recordID("source")
            let source: Saved
            if let passage = context.selection, passage.record == sourceID {
                source = try library.dereference(passage)
            } else {
                source = try await read(sourceID, reason: reason)
            }
            let key = try project.cite(source)
            try await require("Cite source", item: item, path: "\(source.title) @ \(source.revision)", reason: reason, covered: editable)
            var record = item.record
            record.content = .project(project)
            let saved = try await publish(record, target: item.ref, reason: reason, role: "bibliography")
            return describe(saved) + "\nCitation key: " + key
        case "lean_goals", "run_project":
            let code = project.files.keys.sorted().map { name in
                "\(name)\n" + (project.files[name]?.text ?? "[Binary attachment]")
            }.joined(separator: "\n\n")
            try await require("Run \(project.language.rawValue)", item: item, path: project.root, reason: reason,
                              covered: editable, code: code)
            try check()
            guard try library.get(item.id).revision == item.revision else {
                throw Problem.message("This project has changed. Read the revised project first.")
            }
            if tool == "run_project" { return try await result(Runner(library).execute(item)) }
            let path = input["file"].string ?? project.root
            guard project.language == .lean, path.hasSuffix(".lean"), let source = project.files[path]?.text,
                  let line = Int(try input.requiredValue("line")), let column = Int(try input.requiredValue("column")),
                  line > 0, column > 0 else { throw Problem.message("Select a position in a Lean file.") }
            let details = try await Device.engines.inspectLean(source: source, project: Device.leanProject, line: line,
                                                              column: column, path: path, files: library.files(project))
            let goals = details.goals.map { $0.isEmpty ? "No goals here." : $0.joined(separator: "\n") } ?? "Goals unavailable."
            return "\(path) \(line):\(column) @ \(item.revision)\n" + goals + "\n" + details.diagnostics.map(\.description).joined(separator: "\n")
        default: throw Problem.message("Unsupported project operation.")
        }
    }

    private func paper(title: String, abstract: String, body: String) throws -> Project {
        let renderer = try Handout()
        var copy = ReadingCopy(in: try library.read(), format: .handout)
        func typeset(_ source: String, allowStatements: Bool) throws -> String {
            var output = ""
            var cursor = source.startIndex
            for match in source.matches(of: #/\[\[[A-Z]\d[^\]\n]{0,60}\]\]/#) {
                let marker = String(match.0)
                let quoting = marker.hasSuffix(":statement]]")
                let ref = try citations.exact(quoting ? String(marker.dropLast(":statement]]".count)) + "]]" : marker)
                guard available(ref.record), copy.sources.count < 128 else {
                    throw Problem.message("Choose an available reference and use at most 128 readings.")
                }
                let number = copy.passageNumber(ref)
                output += source[cursor..<match.range.lowerBound]
                let link = "\\hyperlink{reading-\(number)}{[\(number)]}"
                if quoting {
                    guard allowStatements else { throw Problem.message("Place source statements in the body of the paper.") }
                    let statement = try renderer.statement(ref, in: library)
                    output += "\n\\begin{quote}\n\(statement)~\(link)\n\\end{quote}\n"
                } else {
                    if output.last == " " { output.removeLast(); output += "~" }
                    output += link
                }
                guard output.utf8.count <= 400_000 else { throw Problem.message("Shorten the quoted passages.") }
                cursor = match.range.upperBound
            }
            return output + source[cursor...]
        }
        let summary = try typeset(abstract, allowStatements: false)
        var sections = try typeset(body, allowStatements: true)
        let marked = copy.sources.count
        if let selection = context.selection, marked == 0 {
            copy.include([selection])
        }
        if let sources = renderer.references(copy.sources, marked: marked) {
            sections += "\n\n" + sources
        }
        var project = try Project.generatedPaper(formattedTitle: renderer.title(title), abstract: summary, body: sections)
        if !copy.sources.isEmpty { project.paperReadings = copy.sources.compactMap(\.target) }
        return project
    }

    private func createProject(_ input: ProviderJSON, reason: String) async throws -> String {
        let label = try input.requiredValue("language").lowercased()
        guard let kind = Project.Kind.allCases.first(where: { $0.rawValue.lowercased() == label }) else {
            throw Problem.message("Choose Lean, Python, SageMath, Notebook or LaTeX.")
        }
        let text = try input.requiredValue("text")
        if kind == .notebook { _ = try NotebookDocument(text) }
        let title = try input.requiredValue("title")
        var project: Project
        if kind == .manuscript {
            project = try paper(title: title, abstract: input.requiredValue("abstract"), body: text)
        } else {
            let path = Project.starter(kind).root
            project = Project(language: kind, root: path, files: [path: .text(text)])
        }
        project.basis = context.selection
        if kind == .lean {
            project.declaration = try input.requiredValue("declaration").trimmed
            project.proofTarget = try input.requiredValue("target").trimmed
        }
        var record = Record(title: title, content: .project(project), goals: goalIDs)
        if let selection = context.selection {
            record.subjects = try library.dereference(selection).record.subjects
        }
        let covered = [.research, .edit].contains(mode) || (mode == .formalize && kind == .lean)
        if !covered && options.access == .scoped {
            guard let id = context.selection?.record ?? goalID else {
                throw Problem.message("Start an editing, research or formalization task to create this project.")
            }
            let source = try await read(id, reason: reason)
            try await require("Create \(kind.rawValue) project", item: source, path: record.title, reason: reason, covered: false)
        }
        let saved = try await publish(record, reason: reason, role: "project")
        if saved.kind != .proposal { createdProjects.insert(saved.id) }
        let references = project.paperReadings.map { "\nLinked workspace references in this paper: \($0.count). No extra linking action needed." } ?? ""
        return describe(saved) + "\nEntry file: " + project.root + references +
            (project.files["sections/introduction.tex"] == nil ? "" : "\nAbstract: sections/abstract.tex\nBody: sections/introduction.tex")
    }
}
