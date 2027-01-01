import Foundation
import Providers

actor WorkspaceTools {
    let library: Library
    let task: UUID
    let context: ContextManifest
    let mode: TutorMode
    let options: AgentOptions
    let hooks: AgentHooks
    let question: Question?
    private var access: Set<TaskGrant> = []
    private var observed: [UUID: String]
    var home: StudyHome?
    var citations = CitationIndex()
    private var citationCount = 0

    func prepareCitations(_ index: CitationIndex) { citations = index }

    private func cite(_ item: Saved, ref: Reference? = nil, passage: String? = nil) -> String {
        guard item.kind != .proposal, available(item.id) else { return "" }
        citationCount += 1
        let key = "T\(citationCount)"
        citations.add(item, at: ref ?? item.ref, key: key, passage: passage)
        return "[[\(key)]] "
    }
    var createdProjects = Set<UUID>()
    private var calls = Set<String>()
    private var approvedDiscoveries: [UUID: Record] = [:]
    private var acquisitions = 0
    private var live = true
    private(set) var waiting: Double = 0
    private(set) var changes: [UUID: String] = [:]
    private(set) var actions: [String] = []
    private(set) var receipts: [Turn.Change] = []
    private(set) var observations: [UUID: String] = [:]

    init(library: Library, task: UUID, context: ContextManifest, mode: TutorMode, options: AgentOptions, hooks: AgentHooks,
         question: Question? = nil) {
        self.question = question
        self.library = library
        self.task = task
        self.context = context
        self.mode = mode
        self.options = options
        self.hooks = hooks
        observed = context.revisions
    }

    static let settingsTools: Set<String> = ["setting_catalog", "change_setting"]
    static let directoryTools: Set<String> = ["workspace_index", "curate_record", "create_subject"]

    static let maxNoteSections = 80

    static let tools: [ProviderTool] = {
        func tool(_ name: String, _ description: String, _ fields: [String: String], optional: [String] = [],
                  additions: [String: ProviderJSON] = [:]) -> ProviderTool {
            var properties = fields.mapValues { ProviderJSON.object(["type": .string("string"), "description": .string($0)]) }
            properties.merge(additions) { _, schema in schema }
            return ProviderTool(name: name, description: description, inputSchema: .object([
                "type": .string("object"), "properties": .object(properties), "additionalProperties": .bool(false),
                "required": .array(fields.keys.sorted().filter { !optional.contains($0) }.map(ProviderJSON.string))
            ]))
        }
        let role: ProviderJSON = .object([
            "type": .string("string"), "enum": .array(Block.Role.allCases.map { .string($0.rawValue) })
        ])
        let sections: ProviderJSON = .object([
            "type": .string("array"), "maxItems": .integer(Int64(maxNoteSections - 1)), "items": .object([
                "type": .string("object"), "additionalProperties": .bool(false),
                "properties": .object(["role": role, "text": .object(["type": .string("string")])]),
                "required": .array([.string("role"), .string("text")])
            ])
        ])
        let id = "Exact workspace record UUID"
        let why = "Briefly explain why the user request needs this action"
        return [
            tool("workspace_index", "List current workspace titles, filing, IDs and revisions. Narrow by type, parent or title. Read content with read_passage.",
                 ["kind": Kind.allCases.filter { $0 != .proposal }.map(\.rawValue).joined(separator: ", "),
                  "within": "Exact goal or subject UUID", "query": "Title contains", "offset": "Start at zero"],
                 optional: ["kind", "within", "query", "offset"]),
            tool("create_subject", "Create a subject or a subfield under an existing subject. Use organize_study to build a whole study plan.",
                 ["title": "New subject name", "parent": "Parent subject UUID for a subfield", "why": why], optional: ["parent"]),
            tool("curate_record", "Organize one current record without changing its contents. label and step-label affect tabs or maps only. Use add-subject to file a goal in a subfield. Parent nests two records of the same type. Rename only on request. Use work-in for new work in an existing goal.",
                 ["record": id, "revision": "Exact revision", "action": "label, step-label, rename, add-subject, remove-subject, add-goal, remove-goal, parent, work-in",
                  "value": "Short label (up to 36 characters), title or destination UUID. For parent use root to detach. Omit for work-in.",
                  "step": "Step UUID from read_passage on the goal, for step-label", "why": why], optional: ["value", "step"]),
            tool("setting_catalog", "List supported global study settings on this Mac, with current values and choices.", [:]),
            tool("change_setting", "Offer a global setting change for approval. Only for an explicit request about this preference.",
                 ["key": "Exact key in setting_catalog", "value": "Exact new value, no units", "why": why]),
            tool("read_passage", "Read a project file, note block or missing PDF text. Group pages of one PDF in a single call. Each page gets its own citation.",
                 ["record": "Issued key like [[R1]] or [[T2]] to reopen that passage, or record UUID", "page": "1-based PDF page or up to six pages, e.g. 3-5,9", "file": "relative filename", "block": "block UUID", "revision": "Exact selected revision when consulting a historical reading", "why": why],
                 optional: ["page", "file", "block", "revision"]),
            tool("search_workspace", "Find cited passages in authorized records by words or an exact symbol.",
                 ["query": "Phrase", "literal": "yes for exact mathematical notation"], optional: ["literal"]),
            tool("calculate", "Evaluate a symbolic expression or a list of related checks locally. Each call saves one linked result. No scripts.",
                 ["expression": "An expression such as factor(x**4-1), or a list such as [sqrt(3^2+4^2), N(sin(pi/3))]"]),
            tool("edit_text", "Replace one complete note section or project file after reading it. Keep unrelated text intact.",
                 ["record": id, "revision": "Exact revision hash that was read", "text": "Full replacement",
                  "file": "relative filename", "block": "block UUID", "why": why], optional: ["file", "block"]),
            tool("organize_study", "Start a goal and editable plan before filing its notes, exercises or projects. Reuse the active goal. Never replace an existing plan.",
                 ["subject": "Broad subject", "subfield": "Narrower subject within it", "goal": "Short goal title",
                  "kind": "For a new module use Course with one step per lecture, tutorial or exam paper. Otherwise omit.",
                  "objective": "What the learner wants to understand", "notation": "Local notation, conventions and assumptions",
                  "record": "Source UUID if different from the current material",
                  "steps": "For a whole chapter use @sections to bind its actual headings in order. Otherwise one step per line, e.g. §2.1 | Define a ring or 2 | Read the lemma (PDF page).", "why": why],
                 optional: ["subject", "subfield", "notation", "record", "kind"]),
            tool("save_exercise", "Create an editable exercise without asserting an attempt or revealing the solution.",
                 ["title": "Short name", "prompt": "Exact question", "hints": "One progressive hint per line. No solution.",
                  "record": "Source UUID if different from study material", "page": "For sourced exercises give the PDF page",
                  "section": "Source section number, e.g. 2.5, especially on shared pages", "why": why],
                 optional: ["hints", "record", "page", "section"]),
            tool("save_note", "File one draft. Give the first block, then optional sections. Roles supply labels. For a numbered lemma use Paragraph with its exact heading and text. Cite inline in prose only.",
                 ["title": "Short name", "text": "First block in Markdown and LaTeX. For Equation or Code use just the body.", "why": why,
                  "kind": Note.Kind.allCases.map(\.rawValue).joined(separator: ", ")],
                 optional: ["kind"], additions: ["role": role, "sections": sections]),
            tool("bind_premise", "Only for an explicit mathematical dependency. Attach a premise to a proof or argument step for future review. Preserve both texts.",
                 ["step": "Exact dependent note section citation key, e.g. [[R1:b2]]",
                  "premise": "Exact supporting note section or local source page key, e.g. [[R2:b1]] or [[T1:p4:s2.1]]",
                  "requirement": "Hypothesis needed here", "why": "How this step uses the premise"], optional: ["requirement"]),
            tool("link_records", "Save a tentative, explained conceptual relationship. Similarity alone cannot establish dependence.",
                 ["from": id, "to": id, "why": "Precise explanation of the relationship and its limits"]),
            tool("next_reading", "Suggest an editable next step for the current work goal tied to an exact source page.",
                 ["record": id, "page": "1-based page number", "title": "Specific next step", "why": why]),
            tool("revise_reading", "Update or move one unfinished reading to reflect a gap or change of direction. Preserve its sources. Never assert mastery.",
                 ["step": "Step UUID", "revision": "Current goal revision", "stage": "Up next, In progress, Discussed or Unclear",
                  "title": "Revised title", "before": "Another step UUID to move this one before", "why": why], optional: ["stage", "title", "before"]),
            tool("find_literature", "Look up public Crossref or arXiv metadata. Send only bibliographic terms. Returns up to five references.",
                 ["query": "Public search terms", "catalog": "arxiv or crossref"]),
            tool("keep_source", "Save one result from find_literature in this goal. Metadata only by default. Request a PDF for reading when available and relevant. Open access does not establish a reuse licence.",
                 ["record": "Exact discovery UUID", "pdf": "yes to request an advertised open-access PDF, up to two per turn", "why": why], optional: ["pdf"]),
            tool("create_project", Project.paperInstructions,
                 ["language": "Lean, Python, SageMath, Notebook or LaTeX", "title": "Project title",
                  "text": "LaTeX body, raw JSON for Notebook, or a complete entry file",
                  "abstract": "Required for LaTeX. One short paragraph with inline math, no environment.",
                  "declaration": "Lean name", "target": "Exact Lean type", "why": why],
                 optional: ["abstract", "declaration", "target"]),
            tool("add_file", "Add a new text file without replacing any existing path.",
                 ["record": id, "revision": "Current revision", "file": "New relative path", "text": "Full contents", "why": why]),
            tool("cite_source", "Add this exact edition to a LaTeX bibliography. Returns the key for a subsequent source edit.",
                 ["record": id, "revision": "Current manuscript revision", "source": "Source UUID", "why": why]),
            tool("lean_goals", "Inspect Lean goals at a one-based line and column in a saved project. Requires execution approval.",
                 ["record": id, "revision": "Current revision", "file": "Relative Lean file", "line": "Line", "column": "Column", "why": why], optional: ["file"]),
            tool("run_project", "Execute a saved LaTeX build, Lean proof, Python, Sage or Jupyter project. Host code needs explicit execution approval.",
                 ["record": id, "revision": "Exact revision hash to run", "why": why])
        ]
    }()

    func finish() { live = false; access.removeAll() }

    func check() throws {
        try Task.checkCancellation()
        guard live else { throw CancellationError() }
    }

    func handle(_ call: ProviderToolCall) async throws -> ProviderToolResult {
        try check()
        guard call.requestID == task, calls.count < 24, calls.insert(call.id).inserted else {
            return ProviderToolResult(text: "This tool request is duplicated, expired, or beyond the 24 actions allowed per turn.", success: false)
        }
        guard question?.allowsTool(call.name) != false else {
            return ProviderToolResult(text: "This action is outside the request.", success: false)
        }
        let label = call.name.replacingOccurrences(of: "_", with: " ").capitalized
        await hooks.progress(label)
        do {
            let response = try await execute(call.name, call.arguments)
            try check()
            actions.append("\(label) · \(response.clipped(160))")
            return ProviderToolResult(text: response.clipped(20_000))
        } catch is CancellationError { throw CancellationError() }
        catch {
            let failure = error.localizedDescription
            actions.append("\(label) · \(failure)")
            return ProviderToolResult(text: failure, success: false)
        }
    }

    func require(_ operation: String, item: Saved, path: String = "", reason: String,
                         covered: Bool, code: String? = nil, confirmation: String? = nil) async throws {
        try check()
        let grant = TaskGrant(operation: operation, record: item.id, revision: item.revision, path: path)
        if confirmation == nil, access.contains(grant) || (code == nil && (covered || options.access == .full)) { return }
        let addition = Addition(task: task, grant: grant, title: confirmation ?? item.title, reason: reason, code: code)
        let start = ContinuousClock.now
        let allowed = await hooks.approve(addition)
        waiting += start.duration(to: .now).inSeconds
        try check()
        try await hooks.prepare()
        try check()
        guard try library.get(item.id).revision == grant.revision else {
            throw Problem.message("The target changed while this permission was pending. Read the latest revision first.")
        }
        actions.append("\(allowed ? "Allowed" : "Skipped") · \(operation) \(item.id) · \(path) @ \(item.revision)")
        guard allowed else { throw Problem.message("Skipped \(operation) on \(item.title). Continue with the original work.") }
        if confirmation == nil { access.insert(grant) }
    }

    func available(_ id: UUID) -> Bool {
        context.excluded?.contains(id) != true && !(context.selectedReply == true && context.selection?.record == id)
    }

    func observe(_ rows: [Saved]) {
        for row in rows {
            if observations[row.id] == nil { observations[row.id] = observed[row.id] ?? row.revision }
            observed[row.id] = row.revision
        }
    }

    func read(_ id: UUID, reason: String) async throws -> Saved {
        guard available(id) else { throw Problem.message("This record is outside the request.") }
        let item = try library.get(id)
        guard !item.record.archived, item.kind != .proposal, !item.record.refers(to: context.excluded ?? []) else { throw Problem.message("Choose an active workspace record.") }
        try await require("Read", item: item, reason: reason, covered: observed[id] == item.revision)
        observe([item])
        return item
    }

    private func passageArguments(_ input: ProviderJSON) throws -> ProviderJSON {
        guard case .object(var fields) = input, let token = input["record"].string,
              token.hasPrefix("[[") else { return input }
        let ref = try citations.issuedPassage(token)
        fields["record"] = .string(ref.record.uuidString)
        for (key, value) in [("revision", ref.revision), ("block", ref.block?.uuidString), ("file", ref.file)] {
            guard let value else { continue }
            if let requested = input[key].string, requested != value {
                throw Problem.message("That field differs from the cited passage. Reuse its key alone.")
            }
            fields[key] = .string(value)
        }
        if let page = ref.page, input["page"] == .null { fields["page"] = .integer(Int64(page)) }
        return .object(fields)
    }

    private func readPages(_ pages: [Int], from item: Saved) throws -> String {
        guard let source = item.record.content.source, source.isPDF,
              pages.allSatisfy({ $0 <= source.pages }) else {
            throw Problem.message("Choose pages available in one saved PDF.")
        }
        let reader = try SourceReader(library: library, source: source)
        let readings = try pages.map { page -> (Int, String) in
            do { return (page, try reader.text(page: page)) }
            catch { throw Problem.message("PDF page \(page) unavailable. Read the other pages separately or attach an image.") }
        }
        let limit = 18_000 / pages.count
        let rows = readings.map { page, text in
            let ref = item.reference(page: page, unit: source.uniqueUnit(on: page)?.id)
            let excerpt = text.clipped(limit)
            let key = cite(item, ref: ref, passage: excerpt)
            let label = source.pageLabel(page).clipped(80)
            return key + label + (excerpt == text ? "" : " · excerpt, read singly for more") + "\n" + excerpt
        }
        return "\(item.title.clipped(180)) · \(item.id) @ \(item.revision)\n" + rows.joined(separator: "\n\n")
    }

    private func execute(_ tool: String, _ input: ProviderJSON) async throws -> String {
        let arguments = try tool == "read_passage" ? passageArguments(input) : input
        let value = arguments.requiredValue
        func id(_ name: String = "record") throws -> UUID { try arguments.recordID(name) }
        let reason = arguments["why"].string?.nonempty ?? "Requested for this turn."
        let goals = goalIDs
        try await hooks.prepare()
        try check()
        if Self.settingsTools.contains(tool) || Self.directoryTools.contains(tool) {
            return try await workspaceAction(tool, input: arguments, reason: reason)
        }
        switch tool {
        case "read_passage":
            if context.selectedReply == true, let selected = context.selection, try id() == selected.record {
                guard (arguments["revision"].string ?? selected.revision) == selected.revision,
                      arguments["block"].string == nil || (try? id("block")) == selected.block else {
                    throw Problem.message("Only one reply from that conversation was attached.")
                }
                return selected.quote
            }
            let (item, pages) = try await passage(arguments, reason: reason)
            if pages.count > 1 { return try readPages(pages, from: item) }
            let content: String
            var target = item.ref
            switch item.record.content {
            case .source(let source) where source.original != nil:
                let page = pages[0]
                target = item.reference(page: page, unit: source.uniqueUnit(on: page)?.id)
                content = try library.text(from: source, page: page)
            case .project(let project):
                let path = arguments["file"].string ?? project.root
                guard let text = project.files[path]?.text else { throw Problem.message("Select a text file.") }
                target = item.reference(file: path)
                content = "\(path)\n" + text
            case .note(let note):
                if arguments["block"].string != nil {
                    target = try item.reference(block: id("block"))
                    guard item.contains(target) else { throw Problem.message("Choose an existing section.") }
                }
                content = note.blocks.filter { arguments["block"].string == nil || arguments["block"].string?.uppercased() == $0.id.uuidString }
                    .map { "\($0.id) · \($0.role.rawValue)\n\($0.text)" }.joined(separator: "\n\n")
            case .conversation(let chat) where arguments["block"].string != nil:
                let key = try id("block")
                guard let turn = chat.turns.first(where: { $0.id == key }) else { throw Problem.message("Choose an existing reply.") }
                target = item.reference(block: key)
                content = turn.question + "\n" + turn.answer
            case .exercise(let exercise) where arguments["block"].string != nil:
                let key = try id("block")
                guard let attempt = exercise.attempts.first(where: { $0.id == key }) else { throw Problem.message("Choose an existing attempt.") }
                target = item.reference(block: key)
                content = attempt.summary + "\n" + attempt.feedback
            case .goal(let goal): content = goal.outline(includeReferences: true, excluding: context.excluded ?? [])
            default: content = item.record.text
            }
            let targetInfo = item.record.content.project?.proofTarget.map { "\nPreserve the target: " + $0 } ?? ""
            return cite(item, ref: target, passage: content) + "\(item.title) · \(item.id) @ \(item.revision)\(targetInfo)\n" + content
        case "search_workspace":
            let entries = try library.read().active.filter {
                available($0.id) && $0.kind != .proposal && !$0.record.refers(to: context.excluded ?? []) && (options.access == .full || observed[$0.id] == $0.revision)
            }
            let results = try PassageSearch.run(value("query"), library: library, entries: entries, literal: arguments["literal"].string == "yes", intent: .tutor)
            let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
            var rows = results.passages.prefix(10).compactMap { hit -> String? in
                guard let item = byID[hit.reference.record] else { return nil }
                observations[item.id] = item.revision
                return cite(item, ref: hit.reference) + "\(hit.title) · \(item.id) @ \(item.revision) \(hit.reference.locator)\n\(hit.text)"
            }
            if rows.isEmpty {
                for ref in results.metadata.prefix(10) {
                    guard let item = byID[ref.record] else { continue }
                    observations[item.id] = item.revision
                    rows.append(cite(item) + "\(item.title) · metadata match only")
                }
            }
            if rows.isEmpty { rows.append("No matching passages in the available material. Try fewer terms.") }
            else if results.engine == "All words" { rows.insert("Matched words. Check notation against the passage.", at: 0) }
            return (rows + results.unavailable.map { "Unavailable: " + $0 }).joined(separator: "\n\n")
        case "edit_text":
            let item = try await read(id(), reason: reason)
            guard try value("revision") == item.revision, item.kind == .note || item.record.content.project != nil else {
                throw Problem.message("Read the current editable note section or project file before replacing it.")
            }
            let file = arguments["file"].string ?? item.record.content.project?.root
            let block = try arguments["block"].string == nil ? nil : id("block")
            let selected = context.selection
            let same = selected?.record == item.id && selected?.revision == item.revision
                && (file == nil || selected?.file == file || (selected?.file == nil && file == item.record.content.project?.root))
                && (block == nil || selected?.block == block)
            let authorized = ([.edit, .formalize].contains(mode) && same) || createdProjects.contains(item.id)
            try await require("Edit", item: item, path: file ?? block?.uuidString ?? "", reason: reason, covered: authorized)
            var edited = item.record
            try edited.edit(text: value("text"), file: file, block: block, author: "Agent")
            return try await submit(edited, target: item.reference(block: block, file: file), reason: reason, role: "edit")
        case "organize_study": return try await organize(arguments, reason: reason)
        case "save_exercise": return try await saveExercise(arguments, reason: reason)
        case "save_note": return try await makeNote(arguments, reason: reason)
        case "revise_reading": return try await reviseReading(arguments)
        case "bind_premise": return try await bindPremise(arguments, reason: reason)
        case "link_records":
            let first = try await read(id("from"), reason: reason)
            let last = try await read(id("to"), reason: reason)
            let relation = Relation(from: first.ref, to: last.ref, tentative: true, reason: reason)
            let record = Record(title: "\(first.title) ↔ \(last.title)", content: .relation(relation), goals: goals)
            return try await submit(record, reason: reason, role: "link")
        case "next_reading":
            guard let goal = goalID else { throw Problem.message("Choose a work goal first.") }
            let book = try await read(id(), reason: reason)
            let item = try await read(goal, reason: reason)
            guard var plan = item.record.content.goal, let source = book.record.content.source,
                  let page = Int(try value("page")), page > 0, page <= source.readingPages else { throw Problem.message("Choose an available page.") }
            let unit = source.uniqueUnit(on: page, preferred: context.selection?.record == book.id ? context.selection?.unit : nil)
            plan.path.append(Milestone(title: try value("title"), reason: reason, source: book.reference(page: page, unit: unit?.id), author: "Agent"))
            var record = item.record
            record.content = .goal(plan)
            return try await submit(record, target: item.ref, reason: reason, role: "reading")
        case "find_literature":
            guard options.literature else { throw Problem.message("Enable literature search for this request first.") }
            let records = try await Catalog.discover(value("query"), via: arguments["catalog"].string == "arxiv" ? .arxiv : .crossref, limit: 5)
            for record in records { approvedDiscoveries[record.id] = record }
            return records.map { record in
                let source = record.content.source
                let access = source?.rights == .openAccess && source?.openPDF != nil ? " · PDF available" : ""
                return "\(record.title) · \(record.id)\(access)\n\(source?.url ?? "")\n\(record.text.clipped(850))"
            }.joined(separator: "\n\n")
        case "keep_source":
            guard var record = try approvedDiscoveries[id()] else { throw Problem.message("Use a result from this turn’s literature search.") }
            record.goals = goals
            if arguments["pdf"].string == "yes" {
                guard acquisitions < 2 else { throw Problem.message("This turn has already requested two PDF downloads.") }
                acquisitions += 1
                record = try await Catalog.downloadPDF(for: record, into: library.vault)
            }
            let response = try await submit(record, reason: reason, role: "literature")
            approvedDiscoveries[record.id] = nil
            guard let source = record.content.source, source.original != nil else { return response }
            return "\(response) · \(source.pages) PDF pages · Licence: \(source.licence.nonempty ?? "unknown")"
        case "calculate":
            let output = try await Runner(library).calculate(value("expression"), goal: goalID)
            let receipt = try await result(output)
            guard output.result.state == .completed else { throw Problem.message(receipt) }
            return receipt
        case "create_project", "add_file", "cite_source", "lean_goals", "run_project":
            return try await projectTask(tool, input: arguments, reason: reason)
        default: throw Problem.message("Unknown workspace operation.")
        }
    }

    func result(_ output: RunOutput) async throws -> String {
        try check()
        let saved = try library.save(output.record, author: "Agent tool")
        receipts.append(.init(saved, reason: output.result.action))
        await hooks.changed(saved)
        let result = output.result
        return cite(saved) + "\(result.action) · \(result.state.rawValue) · \(saved.id)\n\(result.output)\n\(result.diagnostics)"
    }

    func publish(_ record: Record, target: Reference? = nil, reason: String, role: String) async throws -> Saved {
        try await hooks.prepare()
        try check()
        let settings = hooks.settings()
        var candidate = record
        if target == nil, let home, record.goals.contains(home.goal), candidate.subjects.isEmpty {
            candidate.subjects = home.subjects
        }
        let dependsOnProposal = home.map { $0.pending && candidate.goals.contains($0.goal) } ?? false
        let needsReview = settings.reviewChanges || options.reviewChanges || dependsOnProposal ||
            (role == "draft" && (settings.reviewDrafts || options.reviewDrafts))
        let saved = try library.submit(candidate, target: target, explanation: reason, role: role, turn: task, review: needsReview)
        receipts.append(.init(saved, from: target, reason: reason))
        changes[saved.id] = saved.revision
        observed[saved.id] = saved.revision
        await hooks.changed(saved)
        return saved
    }

    private func submit(_ record: Record, target: Reference? = nil, reason: String, role: String) async throws -> String {
        try await describe(publish(record, target: target, reason: reason, role: role))
    }

    func describe(_ item: Saved) -> String {
        cite(item) + "\(item.kind == .proposal ? "Awaiting review" : "Saved") · \(item.title) · \(item.id) @ \(item.revision)"
    }
}
