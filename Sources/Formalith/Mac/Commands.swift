import Foundation
import Vault
import Engines

struct CommandArguments {
    let values: [String]
    let cwd: String

    func argument(_ index: Int) throws -> String {
        guard values.indices.contains(index), !values[index].hasPrefix("--") else {
            throw Problem.message("Missing argument \(index). See formalith help.")
        }
        return values[index]
    }

    func option(_ name: String) -> String? {
        guard let index = values.firstIndex(of: "--" + name), values.indices.contains(index + 1) else { return nil }
        return values[index + 1]
    }

    func singleOption(_ name: String) throws -> String? {
        let flag = "--" + name
        guard let index = values.firstIndex(of: flag) else { return nil }
        guard !values.dropFirst(index + 1).contains(flag) else { throw Problem.message("Specify \(flag) only once.") }
        guard let argument = values.dropFirst(index + 1).first, !argument.hasPrefix("--") else {
            throw Problem.message("Specify a value after \(flag).")
        }
        return argument
    }

    func required(_ name: String) throws -> String {
        guard let value = option(name) else { throw Problem.message("Specify --\(name).") }
        return value
    }

    func id(_ value: String) throws -> UUID {
        guard let uuid = UUID(uuidString: value) else { throw Problem.message("Expected an exact record ID.") }
        return uuid
    }

    func url(_ path: String) -> URL {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath, relativeTo: URL(fileURLWithPath: cwd, isDirectory: true))
            .standardizedFileURL
    }
}

struct RecordSummary: Codable {
    var id: UUID
    var revision: String
    var parents: [String]
    var title: String
    var kind: Kind
    var date: Date
    var author: String
    var text: String?
    var record: Record?
    init(_ item: Saved, full: Bool = false) {
        id = item.id
        revision = item.revision
        parents = item.parents
        title = item.title
        kind = item.kind
        date = item.date
        author = item.author
        if full { text = item.record.text; record = item.record }
    }
}

struct WindowObservation: Codable {
    var workspace: UUID
    var instance: UUID
    var version = Device.version
    var revision = Device.build
    var owner: String
    var root: String
    var records: Int
    var pending: [String]
    var readableWhilePending: [String: String]
    var conflicts: [UUID]
    var review: Int
    var tools: [String: String]
    var selection: UUID?
    var reference: Reference?
    var map: MapSnapshot?
    var transcript: TranscriptState?
    var layout: WorkspaceLayout?
    var fullScreen: Bool?
    var windowVisible = false
    var jobs: [String] = []
}

struct CommandService: Sendable {
    let library: Library
    let instance: UUID
    var owner = "headless"
    var selection: UUID?
    var reference: Reference?
    var map: MapSnapshot?
    var transcript: TranscriptState?
    var layout: WorkspaceLayout?
    var fullScreen: Bool?
    var windowVisible = false
    var jobs: [String] = []
    var prepare: @MainActor @Sendable () throws -> Void = {}

    func handle(_ request: Invocation) async -> Reply {
        do { return try await execute(request) }
        catch { return Reply.failure(error, operation: request.operation) }
    }

    private func execute(_ request: Invocation) async throws -> Reply {
        let args = CommandArguments(values: request.arguments, cwd: request.cwd)
        let op = request.operation
        let state = try library.read()
        func item(_ index: Int = 1) throws -> Saved {
            let id = try args.id(args.argument(index))
            guard let item = state.current[id] else { throw Problem.message("This record is not available.") }
            return item
        }
        func saved(_ record: Record, _ base: String? = nil, _ author: String = "CLI") throws -> Reply {
            let value = try library.save(record, base: base, author: author, operation: op)
            return try .success(RecordSummary(value, full: true))
        }
        func bindProof(_ record: inout Record, customSource: Bool = false) throws {
            let declaration = args.option("declaration")
            let target = args.option("target")
            if declaration == nil && target == nil && !customSource { return }
            guard case .project(var project) = record.content, project.language == .lean else {
                throw Problem.message("Choose a Lean project to set a target.")
            }
            if customSource { project.declaration = ""; project.proofTarget = nil }
            if let declaration { project.declaration = declaration.trimmed }
            if let target { project.proofTarget = target.nonempty }
            record.content = .project(project)
        }
        let goal = try args.option("goal").map(args.id)
        if let goal, state.current[goal]?.kind != .goal { throw Problem.message("Unknown work goal.") }
        switch request.command {
        case "init", "observe", "doctor":
            let available = Dictionary(uniqueKeysWithValues: state.waiting.keys.map { ($0.uuidString, state.current[$0]?.revision ?? "unavailable") })
            return try .success(WindowObservation(workspace: library.id, instance: instance, owner: owner, root: library.root.path,
                                           records: state.current.count, pending: state.pending, readableWhilePending: available, conflicts: Array(state.conflicts.keys),
                                           review: state.reviewCount, tools: Device.installed, selection: selection, reference: reference, map: map, transcript: transcript, layout: layout, fullScreen: fullScreen, windowVisible: windowVisible, jobs: jobs))
        case "backup":
            let directory = try args.url(args.argument(1))
            return try .success(library.backup(to: directory, referencedOnly: args.values.contains("--referenced-only"),
                                                activeOnly: args.values.contains("--active-only"), goal: goal))
        case "storage": return try .success(StorageReport(library))
        case "clear-cache":
            try SearchCache(library).trim(all: true)
            return try .success(StorageReport(library))
        case "validate":
            let issues = try Set(library.vault.verifyIntegrity() + state.pending)
            guard issues.isEmpty else { throw Problem.message(issues.sorted().joined(separator: "\n")) }
            return try .success(["status": "complete", "workspace": library.id.uuidString])
        case "list":
            let kind = args.option("kind")
            return try .success(state.all.filter { (kind == nil || $0.kind.rawValue == kind) && $0.record.belongs(to: goal) }
                .map { RecordSummary($0) })
        case "collect":
            return try collect(args, operation: op, goal: goal, state: state)
        case "new":
            guard let kind = Kind(rawValue: try args.argument(1)) else { throw Problem.message("Unknown record type.") }
            let choice = try args.singleOption("template")
            let author = try args.singleOption("author")
            let abstract = try args.singleOption("abstract")
            let introduction = try args.singleOption("introduction")
            let paperOptions = author != nil || abstract != nil || introduction != nil
            if paperOptions && kind != .manuscript {
                throw Problem.message("Use --author, --abstract and --introduction with a manuscript.")
            }
            var template: ProjectTemplate?
            if let language = kind.projectLanguage {
                if let choice {
                    guard let found = ProjectTemplate(rawValue: choice), language.starters.contains(found) else {
                        throw Problem.message("Choose a \(language.rawValue) template from " + language.starters.map(\.rawValue).joined(separator: ", "))
                    }
                    template = found
                }
                if args.option("text") != nil && (template != nil || paperOptions) {
                    throw Problem.message("Use --text for complete source, or choose a template. Write a first section with --introduction.")
                }
            } else if choice != nil && kind != .note {
                throw Problem.message("Only notes and projects accept --template.")
            }
            var record = try Record.make(kind: kind, title: args.argument(2), goal: goal, template: template,
                                         author: author ?? "", abstract: abstract ?? "", introduction: introduction ?? "")
            record.id = op
            if args.values.contains("--course") {
                guard var course = record.content.goal else { throw Problem.message("Use --course with a new goal.") }
                course.kind = .course
                record.content = .goal(course)
            }
            if kind == .note {
                let outline = choice ?? "blank"
                guard let layout = NoteOutline(rawValue: outline) else { throw Problem.message("Choose a known note template.") }
                let source = try args.option("outline").map { id in
                    try library.dereference(Reference(record: args.id(id), revision: args.required("revision")))
                }
                let note = try (source == nil ? layout : .reuse).make(id: op, goal: goal, model: source)
                record.content = .note(note)
            }
            if let text = args.option("text") { try record.edit(text: text) }
            try bindProof(&record, customSource: kind == .lean && args.option("text") != nil)
            if args.option("source") != nil {
                guard var ref = try contextRequest(args, state: state, goal: goal).selection else {
                    throw Problem.message("Choose a source.")
                }
                if ref.sourceDigest != nil && ref.page != nil {
                    ref = try library.pin(ref, rectangle: args.option("rect"), quote: args.option("quote"))
                }
                switch record.content {
                case .note(var note):
                    note.blocks[0].citations = [ref]
                    note.sources = [ref]
                    record.content = .note(note)
                case .project(var project):
                    project.basis = ref
                    record.content = .project(project)
                case .exercise(var exercise):
                    exercise.source = ref
                    record.content = .exercise(exercise)
                default: throw Problem.message("Link a source to a new note, project or exercise.")
                }
            }
            return try saved(record)
        case "bind":
            let target = try item()
            let base = try args.required("base")
            guard target.revision == base, var ref = try contextRequest(args, state: state, goal: goal).selection,
                  ref.revision == (try args.required("revision")) else {
                throw Problem.message("Check the current note and premise revisions.")
            }
            if ref.sourceDigest != nil {
                ref = try library.pin(ref, rectangle: args.option("rect"), quote: args.option("quote"))
            } else if ref.quote.isEmpty {
                ref.quote = state.current[ref.record]?.record.text.clipped(5000) ?? ""
            }
            let record = try state.bindingPremise(to: target, block: args.id(args.required("block")), reference: ref,
                                                  reason: args.required("reason"), requirement: args.option("requirement"), id: op)
            return try saved(record, base)
        case "reviews":
            struct Review: Encodable {
                var step: ReviewStep
                var reason: String
                var check: String?
            }
            let steps = state.reviewSteps.filter { state.current[$0.note]?.record.belongs(to: goal) == true }
            return try .success(steps.map { Review(step: $0, reason: $0.reason, check: $0.check) })
        case "assess":
            let base = try args.required("base")
            let key = try ReviewStep.ID(note: item().id, block: args.id(args.required("block")), use: args.id(args.required("use")))
            return try saved(state.assessing(key, base: base, check: args.required("check"), evidence: args.required("evidence"),
                                             unresolved: args.values.contains("--gap")), base)
        case "attempt":
            let base = try args.required("base")
            var record = try library.dereference(Reference(record: item().id, revision: base)).record
            guard case .exercise(var exercise) = record.content else { throw Problem.message("Select an exercise.") }
            if let text = args.option("text") { exercise.working.work = text }
            if let support = args.option("support") {
                guard let value = Exercise.Support(rawValue: support) else {
                    throw Problem.message("Choose independent, guided, solution or unspecified.")
                }
                exercise.working.support = value
            }
            let previous = try library.vault.receipt(op).map(Saved.init)
            let date = previous?.record.content.exercise?.attempts.last?.date ?? Date()
            try exercise.submit(id: op, date: date)
            record.content = .exercise(exercise)
            return try saved(record, base)
        case "show":
            let current = try item()
            if let revision = args.option("revision") {
                return try .success(RecordSummary(library.dereference(Reference(record: current.id, revision: revision)), full: true))
            }
            return try .success(RecordSummary(current, full: true))
        case "edit":
            let current = try item()
            let base = try args.required("base")
            var edited = try library.dereference(Reference(record: current.id, revision: base)).record
            let text: String
            if let file = args.option("from") { text = try String(contentsOf: args.url(file), encoding: .utf8) }
            else if args.option("text") == nil && (args.option("declaration") != nil || args.option("target") != nil) {
                try bindProof(&edited)
                return try saved(edited, base)
            } else { text = try args.required("text") }
            try edited.edit(text: text, file: args.option("file"), block: args.option("block").map(args.id), author: "CLI")
            try bindProof(&edited)
            return try saved(edited, base)
        case "replace":
            let id = try args.id(args.argument(1))
            let record = try Codec.decode(Record.self, Data(contentsOf: args.url(args.required("from"))))
            guard record.id == id, record.kind == (try item()).kind else { throw Problem.message("Record ID or kind changed.") }
            return try saved(record, args.required("base"))
        case "diff":
            let id = try args.id(args.argument(1))
            let earlier = try library.dereference(Reference(record: id, revision: args.required("from")))
            let later = try args.option("to").map { try library.dereference(Reference(record: id, revision: $0)) } ?? item()
            let file = args.option("file")
            if let file, earlier.record.content.project?.files[file] == nil && later.record.content.project?.files[file] == nil {
                throw Problem.message("This file is absent from both versions.")
            }
            return try .success(RevisionDiff(earlier, later, file: file, structured: args.values.contains("--structured")))
        case "versions":
            let id = try args.id(args.argument(1))
            return try .success((state.conflicts[id] ?? []).map { RecordSummary($0, full: true) })
        case "resolve":
            let id = try args.id(args.argument(1))
            let heads = try args.required("heads").split(separator: ",").map(String.init)
            guard heads.count >= 2, Set(heads).count == heads.count else {
                throw Problem.message("Provide each conflicting revision once.")
            }
            let versions = try heads.map { try library.dereference(Reference(record: id, revision: $0)) }
            let resolution: Record
            if let text = args.option("text"), let conflict = TextConflict(versions), let first = versions.first {
                resolution = try conflict.resolve(first, replacement: text, author: "CLI")
            } else {
                guard let file = args.option("from"), args.option("text") == nil else {
                    throw Problem.message("This change requires the complete record. Provide --from JSON.")
                }
                resolution = try Codec.decode(Record.self, Data(contentsOf: args.url(file)))
                guard resolution.id == id, versions.allSatisfy({ $0.kind == resolution.kind }) else {
                    throw Problem.message("Keep the original record identity and type.")
                }
            }
            let resolved = try library.resolve(resolution, heads: heads, author: "CLI", operation: op)
            return try .success(RecordSummary(resolved, full: true))
        case "history":
            return try .success(library.history(args.id(args.argument(1))).map { RecordSummary($0) })
        case "receipt":
            let operation = try args.id(args.argument(1))
            if let revision = try library.vault.receipt(operation) {
                if let result = state.current[revision.record], case .result(let run) = result.record.content, run.runRequest != nil {
                    return try .success(RecordSummary(result))
                }
                return try .success(RecordSummary(Saved(revision)))
            }
            throw Problem.message("No complete receipt for that operation.")
        case "restore-original":
            let ref = try Reference(record: args.id(args.argument(1)), revision: args.required("revision"),
                                    sourceDigest: args.required("sha256"))
            let recovered = try library.restoreOriginal(args.url(args.argument(2)), for: ref)
            let available = try library.read().available(ref)
            return try .success(["source": ref.record.uuidString, "revision": ref.revision,
                                 "available": available ? "yes" : "waiting", "preserved": recovered?.path ?? ""])
        case "restore":
            var ref = try item().ref
            ref.revision = try args.required("revision")
            return try saved(library.dereference(ref).record, args.required("base"), "Restored")
        case "assign-readings":
            let target = try item()
            let step = try args.id(args.required("step"))
            var record = target.record
            guard !record.archived, var course = record.content.goal, course.kind == .course,
                  let index = course.path.firstIndex(where: { $0.id == step }) else {
                throw Problem.message("Choose a step in a current course.")
            }
            let list = try Codec.decode([ReadingAssignment].self, args.required("readings").utf8Data)
            course.path[index].assignments = list.isEmpty ? nil : try list.map { try $0.resolve(in: state) }
            record.content = .goal(course)
            return try saved(record, args.required("base"))
        case "course-chat":
            let target = try item()
            let step = try args.id(args.required("step"))
            let discussion = try CourseDiscussion(goal: target.id, step: step, in: state)
            if let chat = discussion.existing { return try .success(RecordSummary(chat, full: true)) }
            return try saved(discussion.record)
        case "path":
            let target = try item()
            let base = try args.required("base")
            let readings = try Codec.decode([ReadingPart].self, args.required("readings").utf8Data)
            let updated = try state.appendingPath(to: target, parts: readings, together: args.values.contains("--together"),
                                                   reason: args.option("reason") ?? "", operation: op)
            return try saved(updated, base)
        case "exercise-preview":
            guard let exercise = try item().record.content.exercise else { throw Problem.message("Choose an exercise.") }
            return try .success(exercise.source.map { try library.exerciseReadings(for: $0) } ?? [])
        case "readings":
            let source = try item()
            let page = try args.option("page").map { value -> Int in
                guard let number = Int(value), number > 0 else { throw Problem.message("Choose a page.") }
                return number
            }
            let unit = try args.option("unit").map(args.id)
            guard let book = source.record.content.source, unit == nil || book.units.contains(where: { $0.id == unit }) else {
                throw Problem.message("Choose a source or one of its units.")
            }
            return try .success(state.previousReadings(source.reference(page: page, unit: unit)))
        case "locate":
            var index = CitationIndex(state.active.filter { $0.record.belongs(to: goal) })
            return try .success(index.links(in: args.argument(1)) ?? [])
        case "context":
            let target = try item()
            guard target.kind == .goal else { throw Problem.message("Select a goal.") }
            return try .success(contextRequest(args, state: state, goal: target.id).assemble(in: library, state: state))
        case "search":
            let query = try args.argument(1)
            return try .success(PassageSearch.run(query, library: library, entries: state.active.filter { $0.record.belongs(to: goal) },
                                                  literal: request.arguments.contains("--literal"), pending: state.pending.count + state.conflicts.count))
        case "margins":
            let raw = args.option("filter") ?? "active"
            guard let filter = MarginFilter(rawValue: raw) else { throw Problem.message("Choose a known margin filter.") }
            return try .success(state.margins(for: args.option("source").map(args.id), goal: goal, filter: filter,
                                              query: args.option("query") ?? ""))
        case "settle":
            let current = try item()
            let base = try args.required("base")
            var edited = try library.dereference(Reference(record: current.id, revision: base)).record
            try edited.settle(!args.values.contains("--reopen"))
            return try saved(edited, base)
        case "annotate":
            let source = try item()
            let page = Int(try args.required("page")) ?? 0
            guard case .source(let value) = source.record.content, page > 0, page <= value.pages else {
                throw Problem.message("Choose a page in the source.")
            }
            let passage = try library.pin(source.reference(page: page), rectangle: args.option("rect"), quote: args.option("quote"))
            let mark = try Annotation(passage: passage, idea: args.required("text"))
            return try saved(Record(id: op, title: "\(source.title) · p. \(page)", content: .annotation(mark), goals: goal.map { [$0] } ?? []))
        case "develop":
            let source = try item()
            guard try args.required("base") == source.revision else { throw Problem.message("The requested revision has changed.") }
            let kind: Project.Kind
            switch try args.required("type") {
            case "python": kind = .script
            case "notebook": kind = .notebook
            case "manuscript": kind = .manuscript
            default: throw Problem.message("Choose python or notebook for a calculation, or manuscript for a note.")
            }
            return try saved(library.develop(source, as: kind, id: op))
        case "calculate", "run", "fix-build":
            return try await executeOnce(request, args: args, goal: goal)
        case "lean-goals":
            let source = try item()
            guard case .project(let project) = source.record.content, project.language == .lean else { throw Problem.message("Open a Lean file.") }
            guard source.revision == (try args.required("base")) else { throw Problem.message("The requested revision has changed.") }
            let path = args.option("file") ?? project.root
            guard let contents = project.files[path]?.text, path.hasSuffix(".lean") else { throw Problem.message("Choose a Lean source file.") }
            let line = Int(try args.required("line")) ?? 0
            let column = Int(try args.required("column")) ?? 0
            let details = try await Device.engines.inspectLean(source: contents, project: Device.leanProject,
                                                              line: line, column: column, path: path, files: library.files(project))
            return try .success(["goals": details.goals ?? [], "state": [details.goals == nil ? "unavailable" : "reported"], "diagnostics": details.diagnostics.map(\.description),
                                 "completions": details.completions.map(\.label), "expectedType": [details.expectedType ?? ""]])
        case "merge", "refresh":
            let after = try request.command == "merge" ? library.merge(args.url(args.argument(1))) : library.reconcile()
            return try .success(["pending": after.pending, "conflicts": after.conflicts.keys.map(\.uuidString)])
        default: return try await extended(request, args: args, state: state)
        }
    }
}
