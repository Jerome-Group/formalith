import Foundation
import Providers
import Engines

extension CommandService {
    func extended(_ request: Invocation, args: CommandArguments, state: LibraryState) async throws -> Reply {
        func item(_ offset: Int = 1) throws -> Saved {
            guard let item = try state.current[args.id(args.argument(offset))] else { throw Problem.message("Choose a saved record.") }
            return item
        }
        let goal = try args.option("goal").map(args.id)
        switch request.command {
        case "working": return try working(request, args: args, state: state)
        case "exchange":
            return try await exchange(request, args: args, goal: goal)
        case "predict":
            let chat = try args.option("chat").map(args.id)
            let conversation = chat.flatMap { state.current[$0] }
            let label = args.option("mode") ?? "Discuss"
            guard let mode = TutorMode.allCases.first(where: { $0.rawValue.lowercased() == label.lowercased() }),
                  chat == nil || conversation?.kind == .conversation else { throw Problem.message("Choose a chat and a valid mode.") }
            var request = try contextRequest(args, state: state, goal: goal ?? conversation?.record.goals.first, chat: chat)
            request.question = try args.argument(1)
            let guide = ComposerGuide(workspace: library.id, state: state, request: request, mode: mode)
            guard args.values.contains("--refine"), guide.canRefine else { return try .success(guide.local) }
            var settings = AgentOptions.load()
            settings.overrideSuggestions(model: args.option("model"), effort: args.option("effort"))
            let result = try await SuggestionCache.shared.refine(guide, options: settings)
            try await prepare()
            let fresh = try ComposerGuide(workspace: library.id, state: library.read(), request: request, mode: mode)
            guard fresh == guide else { throw Problem.message("The context changed. Try again.") }
            return try .success(result)
        case "interpret":
            let question = (try? args.argument(1)) ?? ""
            let image = try args.option("image").map { try CalculationImage.load(args.url($0)) }
            let input = CalculationInput(text: question, image: image)
            if let local = input.localReading(choosing: args.option("variable")) {
                return try .success(local)
            }
            guard args.values.contains("--assist") else {
                throw Problem.message("No local reading. Clarify the expression or use --assist to send this input for interpretation.")
            }
            var settings = AgentOptions.load()
            settings.applyModels(workspace: library.id, chat: nil, project: nil, goal: goal,
                                 model: args.option("model"), effort: args.option("effort"))
            let interpreter = CalculationInterpreter(options: settings)
            return try await .success(interpreter.interpret(input, workspace: library.id, goal: goal))
        case "suggest":
            let target = try item()
            guard target.revision == (try args.required("base")), let offset = Int(try args.required("offset")) else {
                throw Problem.message("Use a current revision and a UTF-16 offset.")
            }
            let file = args.option("file") ?? target.record.content.project?.root
            let cell = try args.singleOption("cell").map { raw in
                guard let number = Int(raw), number >= 1 else { throw Problem.message("Choose a cell starting at 1.") }
                return number - 1
            }
            let query = try InsertionRequest(item: target, file: file, block: args.option("block").map(args.id), offset: offset, cell: cell)
            var settings = AgentOptions.load().forWriting()
            settings.overrideSuggestions(model: args.option("model"), effort: args.option("effort"))
            let suggestion = try await query.complete(options: settings, workspace: library.id, goal: goal)
            try await prepare()
            guard try library.get(target.id).revision == target.revision else {
                throw Problem.message("The editor changed. Request a fresh suggestion.")
            }
            return try .success(suggestion)
        case "transcribe": return try await transcribe(request, args: args)
        case "usage":
            let report = try UsageReport(state: state, local: UsageJournal(library.id).read())
            if let id = try args.option("record").map(args.id) ?? goal {
                guard let group = report.groups.first(where: { $0.id == id }) else { throw Problem.message("No recorded usage for this item.") }
                return try .success(group)
            }
            return try .success(report)
        case "models":
            let client = ProviderClient(codexExecutable: Device.codex)
            if args.values.contains("--account") { return try await .success(client.catalog(for: AgentOptions.load().route)) }
            return try await .success(client.models(for: AgentOptions.load().route))
        case "editions":
            guard let book = try item().record.content.source else { throw Problem.message("Choose a source.") }
            return try .success((book.editionLinks ?? []).map { EditionSummary(id: $0.id, link: $0) })
        case "discover", "material", "cite", "edition":
            return try await literature(request, args: args, state: state)
        case "import":
            let url = try args.url(args.argument(1))
            let requested = args.option("type").flatMap { type in Source.Kind.allCases.first { $0.rawValue.lowercased() == type.lowercased() } }
            if args.option("type") != nil && requested == nil { throw Problem.message("Unknown material type.") }
            let records = try Transfer(library: library).intake(url, goal: goal, kind: requested, root: args.option("root"))
            var imported: [RecordSummary] = []
            for (index, value) in records.enumerated() {
                try Task.checkCancellation()
                var record = value
                record.id = request.importID(at: index)
                if let earlier = try library.vault.receipt(record.id) {
                    let original = try Saved(earlier)
                    guard earlier.author == "Import", record.wasImported(as: original.record) else {
                        throw Problem.message("This import ID already names other content. Choose a new operation ID.")
                    }
                    imported.append(RecordSummary(original))
                } else {
                    let result = try library.save(record, author: "Import", operation: record.id)
                    imported.append(RecordSummary(result))
                }
            }
            return try .success(imported)
        case "export":
            let entry = try item()
            guard let mode = ExportMode(rawValue: args.option("format") ?? "original"), ExportMode.available(for: entry).contains(mode) else {
                throw Problem.message("Choose a supported export format.")
            }
            let folder = try args.url(args.argument(2))
            let selection = try args.option("inputs").map { try Set(Codec.decode([String].self, $0.utf8Data)) }
            let files = try Transfer(library: library).export(entry, to: folder, mode: mode, inputs: selection)
            return try .success(["files": files])
        case "ask":
            let fresh = try args.argument(1) == "new"
            let id = fresh ? request.operation : try args.id(args.argument(1))
            let chat = state.current[id]
            guard fresh || chat?.kind == .conversation else { throw Problem.message("Select a conversation or use ask new.") }
            if fresh, let chat, chat.record.content.conversation?.turns.first?.id != id {
                throw Problem.message("This operation already identifies another record.")
            }
            var context = try contextRequest(args, state: state, goal: goal ?? chat?.record.goals.first, chat: id)
            var reply: Reference?
            if let token = args.option("reply-to") {
                guard let item = try state.current[args.id(token)], let mark = item.record.content.annotation,
                      item.revision == (try args.required("base")), context.selection == nil,
                      !context.excluded.contains(item.id), !context.excluded.contains(mark.passage.record) else {
                    throw Problem.message("Choose a current annotation with --base, without a different source or an exclusion.")
                }
                reply = item.ref
                context.additional.insert(item.id)
                context.selection = mark.passage
            }
            let requestedMode = args.option("mode") ?? "Discuss"
            guard let mode = TutorMode.allCases.first(where: { $0.rawValue.lowercased() == requestedMode.lowercased() }) else {
                throw Problem.message("Unknown conversation mode.")
            }
            var options = AgentOptions.load()
            if let name = try args.singleOption("profile") {
                guard let profile = MathProfile.allCases.first(where: { $0.rawValue.lowercased() == name.lowercased() }) else {
                    throw Problem.message("Choose --profile light, balanced or deep.")
                }
                options.profile = profile
            }
            let project = context.selection.flatMap { state.current[$0.record] }.flatMap { $0.record.content.project == nil ? nil : $0.id }
            options.applyModels(workspace: library.id, chat: id, project: project, goal: context.goal,
                                model: args.option("model"), effort: args.option("effort"))
            if args.values.contains("--full") && args.values.contains("--scoped") {
                throw Problem.message("Choose --full or --scoped.")
            }
            if args.values.contains("--full") { options.access = .full }
            if args.values.contains("--scoped") { options.access = .scoped }
            options.literature = args.values.contains("--literature")
            if args.values.contains("--review") { options.reviewChanges = true }
            let question = try Question(id: request.operation, chat: id, goal: context.goal,
                                        text: args.argument(2), mode: mode, selection: context.selection,
                                        additional: context.additional, excluded: context.excluded,
                                        annotate: reply != nil || args.values.contains("--annotate"), replyingTo: reply, companions: context.companions, options: options,
                                        retryOf: args.option("retry-of").map(args.id))
            let answer = try await Session(library: library).ask(question, createChat: fresh)
            return try .success(answer.turn)
        case "trace":
            let conversation = try item()
            let turnID = try args.id(args.argument(2))
            guard let turn = conversation.record.content.conversation?.turns.first(where: { $0.id == turnID }),
                  let request = turn.request else { throw Problem.message("No saved request for this turn.") }
            return try .success(Codec.decode(AgentTrace.self, library.vault.data(request)))
        case "review":
            let value = try item()
            guard value.revision == (try args.required("base")) else { throw Problem.message("The proposal changed.") }
            let choice = try args.argument(2)
            guard ["accept", "decline"].contains(choice) else { throw Problem.message("Specify accept or decline.") }
            var fileChat: Reference?
            if let id = try args.option("file-chat").map(args.id) {
                guard choice == "accept", let chat = state.current[id],
                      chat.revision == (try args.required("chat-base")) else {
                    throw Problem.message("Accept a plan with the current revision of its starting chat.")
                }
                fileChat = chat.ref
            }
            let applied = try library.review(value, accept: choice == "accept", fileChat: fileChat)
            return try .success(RecordSummary(applied ?? library.get(value.id), full: true))
        default: throw Problem.message("Unknown command. See formalith help.")
        }
    }
}

extension CommandService {
    private struct ExchangePreview: Encodable {
        let branch: String
        let commit: String
        let needsPull: Bool
        let incoming: [String]
        let overlapping: [String]
        let outgoing: [String]
        let deletions: [String]
    }

    func exchange(_ request: Invocation, args: CommandArguments, goal: UUID?) async throws -> Reply {
        let action = try args.argument(1)
        guard ["compare", "import", "pull", "push"].contains(action) else { throw Problem.message("Choose import, compare, pull or push.") }
        let remote: ManuscriptGit
        if let repo = args.option("repository"), args.option("project") == nil {
            remote = try ManuscriptGit(repository: args.url(repo))
        } else {
            guard args.option("repository") == nil else { throw Problem.message("Choose one destination.") }
            remote = try ManuscriptGit(overleaf: args.required("project"))
        }
        let name = try args.argument(2)
        let local = action == "import" ? nil : try library.get(args.id(name))
        if let local {
            guard local.kind == .manuscript, local.revision == (try args.required("base")) else { throw Problem.message("Choose a current manuscript revision.") }
        }
        let exchange = try await Collaboration.compare(remote, in: library, project: local)
        let changes = exchange.incoming?.changes ?? []
        let version = exchange.version
        if action == "compare" {
            return try .success(ExchangePreview(branch: version.branch, commit: version.commit, needsPull: !exchange.connected,
                                                 incoming: changes.map(\.path), overlapping: changes.filter { $0.choice == nil }.map(\.path),
                                                 outgoing: exchange.connected ? exchange.outgoing : [],
                                                 deletions: exchange.connected ? exchange.outgoing.filter { local?.record.content.project?.files[$0] == nil } : []))
        }
        if local != nil {
            guard try args.required("commit") == version.commit else { throw Problem.message("The remote project changed. Compare it again.") }
        }
        if action == "push" {
            let paths = try Codec.decode([String].self, args.required("files").utf8Data)
            let result = try await exchange.publish(paths: Set(paths), operation: request.operation)
            return try .success(RecordSummary(result, full: true))
        }
        guard !changes.contains(where: { $0.choice == nil || $0.incoming == nil }) else {
            throw Problem.message("Review overlapping edits or file removals in the desktop exchange panel.")
        }
        if exchange.connected, let local { return try .success(RecordSummary(local, full: true)) }
        return try await .success(RecordSummary(exchange.apply(title: name, goal: goal, root: args.option("root"), operation: request.operation), full: true))
    }
}

extension CommandService {
    func contextRequest(_ args: CommandArguments, state: LibraryState, goal: UUID?, chat: UUID? = nil) throws -> ContextRequest {
        func ids(_ name: String) throws -> Set<UUID> {
            try Set((args.option(name) ?? "").split(separator: ",").map { try args.id(String($0)) })
        }
        var request = try ContextRequest(goal: goal, chat: chat, additional: ids("include"), excluded: ids("exclude"),
                                         question: args.option("question")?.trimmed ?? "",
                                         fullWorkspace: args.values.contains("--full") || (!args.values.contains("--scoped") && AgentOptions.defaultAccess == .full))
        guard request.additional.isDisjoint(with: request.excluded),
              request.additional.allSatisfy({ id in
                  guard let value = state.current[id] else { return false }
                  return !value.record.archived && ![Kind.conversation, .proposal].contains(value.kind)
              }) else { throw Problem.message("Include available records only and remove conflicting exclusions.") }
        if let stepID = args.option("step") {
            let key = try args.id(stepID)
            guard let goal, let step = state.current[goal]?.record.content.goal?.path.first(where: { $0.id == key }),
                  args.option("source") == nil, args.option("reply-to") == nil, let source = step.source,
                  !request.excludes(source.record) else {
                throw Problem.message("Choose one linked step in this goal, without a different source or an exclusion.")
            }
            request.selection = source
            request.companions = (step.companions ?? []).filter { !request.excludes($0.record) }
        }
        if let target = args.option("source") {
            let id = try args.id(target)
            guard var source = state.current[id], !request.excluded.contains(id) else {
                throw Problem.message("Choose an available record for --source.")
            }
            if let revision = args.option("revision") {
                source = try library.dereference(Reference(record: id, revision: revision))
            }
            if let material = source.record.content.source {
                let unit = try args.option("unit").map(args.id)
                let first = material.units.first { $0.id == unit }?.first ?? 1
                var page = Int(args.option("page") ?? String(first)) ?? 0
                if let label = args.option("printed") {
                    let matches = material.positions(printed: label)
                    guard args.option("page") == nil, matches.count == 1 else {
                        throw Problem.message("Printed page is missing or ambiguous. Choose one --page by PDF position.")
                    }
                    page = matches[0]
                }
                request.selection = source.reference(page: page, unit: unit)
            } else {
                let name = args.option("file")
                let block = try args.option(args.values.first == "bind" ? "section" : "block").map(args.id)
                let section = source.record.content.note?.blocks.first { $0.id == block }
                let attempt = source.record.content.exercise?.attempts.first { $0.id == block }
                let answer = source.record.content.conversation?.turns.first { $0.id == block }
                guard block == nil || section != nil || attempt != nil || (answer != nil && ["ask", "context", "predict"].contains(args.values.first ?? "")), name.map({ source.record.content.project?.files[$0] != nil }) ?? true else {
                    throw Problem.message("Choose an existing file, note block, exercise attempt or chat reply.")
                }
                request.selection = source.reference(block: block, file: name, quote: (section?.text ?? attempt?.summary ?? "").clipped(8000))
            }
        }
        if args.values.contains("--page-image") || args.values.contains("--through") {
            guard args.values.first == "ask", args.values.contains("--page-image"),
                  try args.singleOption("source") != nil, try args.singleOption("page") != nil,
                  let ref = request.selection, request.companions.isEmpty else {
                throw Problem.message("Use ask with --source ID --page N --page-image and an optional --through LAST.")
            }
            let last = try args.singleOption("through").map { value in
                guard let page = Int(value) else { throw Problem.message("Supply the last PDF page number.") }
                return page
            }
            let pages = try library.pageImages(ref, through: last)
            request.selection = pages.first
            request.companions = pages.rest
        }
        return request
    }
}
