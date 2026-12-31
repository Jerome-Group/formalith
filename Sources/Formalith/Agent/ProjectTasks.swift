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

    private func createProject(_ input: ProviderJSON, reason: String) async throws -> String {
        let label = try input.requiredValue("language").lowercased()
        guard let kind = Project.Kind.allCases.first(where: { $0.rawValue.lowercased() == label }) else {
            throw Problem.message("Choose Lean, Python, SageMath, Notebook or LaTeX.")
        }
        let text = try input.requiredValue("text")
        if kind == .notebook { _ = try NotebookDocument(text) }
        let title = try input.requiredValue("title")
        var project: Project
        if kind == .manuscript && !text.contains(#"\documentclass"#) && !text.contains(#"\begin{document}"#) {
            project = .manuscript(formattedTitle: TeX.heading(title), body: text)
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
        return describe(saved) + "\nEntry file: " + project.root +
            (project.files["sections/introduction.tex"] == nil ? "" : "\nBody: sections/introduction.tex")
    }
}
