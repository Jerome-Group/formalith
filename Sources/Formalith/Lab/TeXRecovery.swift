import Engines
import Foundation

extension Runner {
    func texResult(build: TeXBuild, item: Saved, report: String? = nil, candidate: TeXBuild? = nil) throws -> RunOutput {
        guard let project = item.record.content.project, let source = project.files[project.root]?.text else {
            throw Problem.message("The manuscript has no entry file.")
        }
        var files = [String: Data]()
        files[build.succeeded ? "manuscript.pdf" : "partial.pdf"] = build.pdf
        files["manuscript.synctex.gz"] = build.syncTeX
        files["synctex-base.txt"] = build.navigation?.projectPath.utf8Data
        files["build.log"] = build.log?.utf8Data
        files["repair.txt"] = report?.utf8Data
        files["proposed.pdf"] = candidate?.pdf
        let versions = ["latexmk": build.latexmkVersion, "TeX": build.texEngineVersion].compactMapValues { $0 }
        var result = try output(action: report == nil ? "LaTeX build" : "Build repair", source: source,
                                run: build.run, success: build.succeeded, diagnostics: build.diagnostics,
                                value: report ?? (build.succeeded ? "PDF compiled" : "Build failed"),
                                versions: versions, files: files, goals: item.record.goals, title: item.title,
                                input: item.reference(file: project.root))
        result.tex = build
        return result
    }

    func repair(_ item: Saved, review: Bool, prepare: @MainActor @Sendable () throws -> Void = {}) async throws -> RunOutput {
        guard var project = item.record.content.project, project.language == .manuscript else {
            throw Problem.message("Choose a LaTeX manuscript.")
        }
        func check() async throws {
            try Task.checkCancellation()
            try await prepare()
            guard try library.get(item.id).revision == item.revision else {
                throw Problem.message("The manuscript changed during repair. Build the new revision first.")
            }
        }

        try await check()
        let baseline = try await engines.compileTeX(files: library.files(project), root: project.root, limits: .init(timeout: 90))
        try Task.checkCancellation()
        guard !baseline.succeeded else {
            return try texResult(build: baseline, item: item, report: "The current revision already compiles. No edits made.")
        }
        var build = baseline
        var changes = [String]()
        var stop = "The remaining error needs your judgment. Check the first diagnostic."
        while changes.count < 3 {
            guard case .exited = build.run.outcome,
                  let diagnostic = build.diagnostics.first(where: { $0.severity == .error }),
                  let repair = build.repairs.first(where: { $0.location == diagnostic.location && $0.edit != nil }),
                  let edit = repair.edit, diagnostic.message.contains("Undefined control sequence"),
                  let source = project.files[edit.location.path]?.text else { break }
            let index = edit.location.line - 1
            var lines = source.components(separatedBy: "\n")
            let change = "\(edit.location.path) · line \(index + 1)   \(repair.summary)"
            guard lines.indices.contains(index), lines[index] == edit.original, !changes.contains(change) else {
                stop = "The same error persisted after rebuilding."
                break
            }
            try await check()
            lines[index] = edit.replacement
            project.files[edit.location.path] = .text(lines.joined(separator: "\n"))
            changes.append(change)
            build = try await engines.compileTeX(files: library.files(project), root: project.root, limits: .init(timeout: 90))
            try Task.checkCancellation()
            if build.succeeded { break }
        }
        let details = changes.joined(separator: "\n")
        guard build.succeeded else {
            if changes.count == 3 { stop = "Stopped at the three-edit limit." }
            let remaining = build.diagnostics.first(where: { $0.severity == .error })?.description
            let report = ["No edits saved. " + stop, changes.isEmpty ? nil : "Tried in a copy\n" + details, remaining]
                .compactMap { $0 }.joined(separator: "\n")
            return try texResult(build: baseline, item: item, report: report)
        }
        var candidate = item.record
        candidate.content = .project(project)
        let report = "PDF compiled after \(changes.count) correction\(changes.count == 1 ? "" : "s").\n" + details
        let saved = try await commitRepair(candidate, original: item, report: report, review: review, prepare: prepare)
        if saved.kind == .proposal {
            let message = "Original unchanged. Review proposal \(saved.id).\n" + report
            return try texResult(build: baseline, item: item, report: message, candidate: build)
        }
        return try texResult(build: build, item: saved, report: report)
    }

    @MainActor
    private func commitRepair(_ candidate: Record, original: Saved, report: String,
                              review: Bool, prepare: @MainActor @Sendable () throws -> Void) throws -> Saved {
        try prepare()
        guard try library.get(original.id).revision == original.revision else {
            throw Problem.message("The manuscript changed while rebuilding. No edits saved.")
        }
        return try library.submit(candidate, target: original.ref, explanation: report, role: "Build repair", turn: nil,
                                  review: review || AgentOptions.load().reviewChanges, author: "Build repair")
    }
}

extension ResultRecord {
    var mappedPDF: String? {
        guard files["manuscript.synctex.gz"] != nil, files["synctex-base.txt"] != nil else { return nil }
        return files["manuscript.pdf"] ?? files["partial.pdf"]
    }

    func navigation(_ item: Saved, library: Library) throws -> TeXNavigation {
        guard let project = item.record.content.project, input?.record == item.id, input?.revision == item.revision,
              let map = files["manuscript.synctex.gz"], let pdf = mappedPDF, let base = files["synctex-base.txt"],
              let directory = String(data: try library.vault.data(base), encoding: .utf8) else {
            throw Problem.message("Build the current revision to enable source navigation.")
        }
        return try TeXNavigation(pdf: library.vault.data(pdf), syncTeX: library.vault.data(map), root: project.root,
                                 capturedPaths: Set(project.files.keys), projectPath: directory)
    }
}


struct BuildPreview {
    let good: ResultRecord?
    let partial: ResultRecord?

    init(_ results: [(Saved, ResultRecord)]) {
        good = results.first { $0.1.state == .completed && $0.1.files["manuscript.pdf"] != nil }?.1
        partial = results.first?.1.files["partial.pdf"] == nil ? nil : results.first?.1
    }

    func visible(preferPartial: Bool) -> ResultRecord? {
        preferPartial ? partial ?? good : good ?? partial
    }
}
