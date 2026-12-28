import Foundation
import Providers

extension CommandService {
    func extended(_ request: Invocation, args: CommandArguments, state: LibraryState) async throws -> Reply {
        func item(_ offset: Int = 1) throws -> Saved {
            guard let item = try state.current[args.id(args.argument(offset))] else { throw Problem.message("Choose a saved record.") }
            return item
        }
        let goal = try args.option("goal").map(args.id)
        switch request.command {
        case "models":
            let client = ProviderClient(codexExecutable: Device.codex)
            return try await .success(client.models(for: AgentOptions.load().route))
        case "discover":
            let provider: Catalog.Provider = args.values.contains("--arxiv") ? .arxiv : .crossref
            return try await .success(Catalog.discover(args.argument(1), via: provider))
        case "import":
            let url = try args.url(args.argument(1))
            let requested = args.option("type").flatMap { type in Source.Kind.allCases.first { $0.rawValue.lowercased() == type.lowercased() } }
            if args.option("type") != nil && requested == nil { throw Problem.message("Unknown material type.") }
            let records = try Transfer(library: library).intake(url, goal: goal, kind: requested, root: args.option("root"))
            var imported: [RecordSummary] = []
            for (index, value) in records.enumerated() {
                try Task.checkCancellation()
                var record = value
                if index == 0 { record.id = request.operation }
                let existing = state.current[record.id]
                if let existing, let previous = try library.vault.history(existing.id).first(where: { $0.operation == request.operation }),
                   existing.kind == record.kind, existing.title == record.title, record.assets == existing.record.assets {
                    imported.append(RecordSummary(try Saved(previous)))
                } else {
                    let result = try library.save(record, author: "Import", operation: index == 0 ? request.operation : UUID())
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
            let files = try Transfer(library: library).export(entry, to: folder, mode: mode)
            return try .success(["files": files])
        case "ask":
            let chat = try item()
            guard chat.kind == .conversation else { throw Problem.message("Select a conversation.") }
            var selection: Reference?
            if let target = args.option("source") {
                guard let source = try state.current[args.id(target)] else { throw Problem.message("Unknown source record.") }
                if let material = source.record.content.source {
                    let page = Int(args.option("page") ?? "1") ?? 0
                    let quote = try library.text(from: material, page: page)
                    selection = source.reference(page: page, quote: quote.clipped(12_000))
                } else {
                    let name = args.option("file")
                    let block = try args.option("block").map(args.id)
                    selection = source.reference(block: block, file: name, quote: source.record.text.clipped(8000))
                }
            }
            let requestedMode = args.option("mode") ?? "Discuss"
            guard let mode = TutorMode.allCases.first(where: { $0.rawValue.lowercased() == requestedMode.lowercased() }) else {
                throw Problem.message("Unknown conversation mode.")
            }
            var options = AgentOptions.load()
            if args.values.contains("--full") { options.access = .full }
            if args.values.contains("--review") { options.reviewChanges = true }
            let question = try Question(id: request.operation, chat: chat.id, goal: goal ?? chat.record.goals.first,
                                        text: args.argument(2), mode: mode, selection: selection,
                                        annotate: args.values.contains("--annotate"), options: options)
            let answer = try await Session(library: library).ask(question)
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
            let applied = try library.review(value, accept: choice == "accept")
            return try .success(RecordSummary(applied ?? library.get(value.id), full: true))
        default: throw Problem.message("Unknown command. See formalith help.")
        }
    }
}
