import AppKit
import Foundation

enum CLI {
    static let usage = """
    Formalith  ·  A mathematical workspace

    Open the app with Formalith --gui [folder]. For structured commands:
      formalith --workspace <folder> [--operation <UUID>] [--instance <UUID>] <command>

    init | doctor | observe | validate | refresh | merge <other-copy>
    storage | clear-cache | backup NEW_DIRECTORY [--referenced-only] [--active-only] [--goal ID]
    Private copies keep complete linked histories and can include other goals. Merge restores omitted work.
    list [--kind KIND] [--goal ID] | show ID [--revision HASH] | history ID
    new goal|subject|note|conversation|exercise|manuscript|python|sage|notebook|lean TITLE [--goal ID] [--text TEXT]
    new manuscript TITLE [--template formalith|ams|elsevier|ieee|blank] [--author NAME] [--abstract TEX] [--introduction TEX]
    new lean TITLE [--template real|induction|logic|blank]
    new python TITLE [--template factor|linear|plot|blank]
    new sage TITLE [--template permutations|field|matrix|blank]
    new notebook TITLE [--template investigation|sequence|blank]
    new note TITLE [--template reading|concept|lemma|paper|counterexample|experiment|journal | --outline NOTE --revision HASH]
    new goal TITLE --course | course-chat GOAL --step ID
    path GOAL --base HASH --readings JSON_ARRAY [--together] [--reason TEXT]
    assign-readings GOAL --base HASH --step ID --readings JSON_ARRAY
        Replace one step's reading list. Use title, record, revision and for PDFs page, through and optional unit and stopBefore.
    Each reading has record and revision. Supply optional unit and page.
    exercise-preview EXERCISE
    readings SOURCE [--page N | --unit ID]
    collect (TITLE | --append NOTE --base HASH) --items ID[@HASH],ID[@HASH] [--goal ID] [--review]
    edit ID --base HASH (--text TEXT | --from PATH) [--file NAME | --block ID]
    bind NOTE --base HASH --block ID --source ID --revision HASH [--section ID | --page N] --reason TEXT [--requirement TEXT]
    reviews [--goal ID] | assess NOTE --base HASH --block ID --use PREMISE_ID --check TOKEN --evidence TEXT [--gap]
    diff ID --from HASH [--to HASH] [--file NAME | --structured]
    versions ID | resolve ID --heads HASH,HASH (--text TEXT | --from JSON)
    replace ID --base HASH --from JSON | restore ID --base HASH --revision HASH
    locate TEXT [--goal ID]
    receipt OPERATION_ID | context GOAL_ID [--question TEXT] | search QUERY [--literal] [--goal ID]
    import FILE [--goal ID] [--root FILE] [--type TYPE] | discover QUERY [--arxiv]
    discover QUERY [--arxiv] --keep DOI_OR_URL [--goal ID] [--pdf]
    material SOURCE --base HASH (--attach FILE | --doi | --pdf)
    editions SOURCE | edition SOURCE --base HASH --link ID (--page N | --keep-original) --reason TEXT
    cite MANUSCRIPT --base HASH --source ID --revision HASH [--file NAME --offset UTF16]
    working list PROJECT | working create PROJECT --base HASH
    working compare|apply PROJECT --base HASH --copy ID
      To apply, include --snapshot HASH from compare and optional --choices '{"main.tex":"incoming","notes.md":"local"}'
    exchange import TITLE --project OVERLEAF_ID [--root NAME] [--goal ID]
    exchange compare|pull|push ID --base HASH --project OVERLEAF_ID
      Use --repository FOLDER instead for local Git. Pull and push need --commit HASH
      from compare. Push also requires --files JSON_ARRAY_OF_REVIEWED_PATHS.
    export ID NEW_DIRECTORY [--format original|json|bib|ris|pdf|reviewPDF|overleaf|bundle]
    Bundles include all inputs by default. Select files with --inputs JSON_ARRAY
    predict DRAFT [--chat ID] [--mode MODE] [--goal ID] [--refine] [--model NAME] [--effort LEVEL]
    suggest ID --base HASH --offset UTF16 [--file NAME [--cell N] | --block ID] [--model NAME] [--effort LEVEL]
    transcribe SOURCE_ID --base HASH --page N [--through LAST | --text TEXT | --remove]
    annotate SOURCE_ID --page N [--quote TEXT] [--rect X,Y,WIDTH,HEIGHT] --text IDEA [--goal ID]
    margins [--source ID] [--query TEXT] [--filter active|questions|ideas|answered|repeated|earlier|settled|all]
    settle ANNOTATION --base HASH [--reopen]
    restore-original SOURCE_ID FILE --revision HASH --sha256 DIGEST
    develop NOTE_ID --base HASH --type manuscript
    develop CALCULATION_ID --base HASH --type python|notebook
    fix-build PROJECT_ID --base HASH [--review]
    interpret [QUESTION] [--variable NAME] [--image FILE] [--assist [--model NAME] [--effort LEVEL]]
    interpret previews a formula. Only --assist may send the question or image to a model.
    calculate EXPRESSION [--goal ID] | run PROJECT_ID --base HASH [--kernel NAME]
    For Lean new/edit, set --declaration NAME and optionally --target TYPE
    attempt EXERCISE_ID --base HASH [--text WORK] [--support independent|guided|solution|unspecified]
    Link a new note, project or exercise to --source ID [--revision HASH] [--block ID | --page N]
    On PDFs, --rect X,Y,WIDTH,HEIGHT uses points from the top left. --quote TEXT checks an exact passage.
    lean-goals ID --base HASH --line N --column N [--file NAME] | ask CHAT_ID|new QUESTION [--source ID --page N]
    ask options: [--profile light|balanced|deep] [--model NAME] [--effort LEVEL] --mode MODE [--retry-of TURN] [--annotate | --reply-to ANNOTATION --base HASH] --review [--full | --scoped] [--literature] --goal ID
    ask --source ID --page N --page-image [--through LAST] attaches one to four PDF pages as images.
    ask and context: --step ID or --source ID [--revision HASH] [--unit ID --page N | --printed LABEL | --file NAME | --block ID]
                     --include ID,ID --exclude ID,ID
    For one exchange in a fresh chat use --source CHAT_ID --block TURN_ID [--revision HASH]
    trace CHAT_ID TURN_ID | review PROPOSAL_ID accept|decline --base HASH [--file-chat ID --chat-base HASH]
    window show|close|workspaces|resume|fullscreen|normal|fit | window WIDTH HEIGHT
    With --gui FOLDER --verify-ui and --instance, window \(WindowReviewAction.allCases.map(\.rawValue).joined(separator: "|"))
    window audit VIEW (see bin/verify-learning --audit for a list of review views)
    window compose JSON fills a draft. window submit also requires --verify-ui --live-codex and Codex sign-in.
    select ID [--block ID | --file NAME --line N | --page N | --unit ID] [--bookmark] [--map | --beside] | select --map | select --home | select --back
    usage [--record ID] | views [VIEW_ID] | jobs | cancel JOB_ID | models [--account]

    Keep the operation ID for retry or receipt lookup. Both run and lean-goals execute the
    selected code on this Mac. Inspect the saved result state and diagnostics.
    """

    static func dispatch(_ commandLine: [String]) async -> Reply {
        guard !commandLine.contains("--help"), commandLine.first != "help" else {
            return Reply(code: 0, data: usage.utf8Data)
        }
        var arguments = commandLine
        var operation = UUID()
        do {
            func extract(_ name: String) throws -> String? {
                guard let index = arguments.firstIndex(of: name) else { return nil }
                guard arguments.indices.contains(index + 1) else { throw Problem.message("Missing \(name) value.") }
                let value = arguments[index + 1]
                arguments.removeSubrange(index...index + 1)
                return value
            }
            guard let location = try extract("--workspace"), !location.isEmpty, !arguments.isEmpty else {
                throw Problem.message("Specify --workspace and a command. See formalith help.")
            }
            func uuid(_ name: String) throws -> UUID? {
                guard let string = try extract(name) else { return nil }
                guard let uuid = UUID(uuidString: string) else { throw Problem.message("Expected a UUID for \(name).") }
                return uuid
            }
            operation = try uuid("--operation") ?? operation
            let expected = try uuid("--instance")
            let url = URL(fileURLWithPath: (location as NSString).expandingTildeInPath, isDirectory: true)
            let library = try Library(url, create: arguments.first == "init" && expected == nil)
            let request = Invocation(library: library, operation: operation, arguments: arguments, instance: expected)
            if expected != nil { return try Writer.forward(request, to: library) }
            if ["observe", "doctor", "jobs", "cancel", "select", "views", "window", "search"].contains(request.command) {
                if let reply = try? Writer.forward(request, to: library) { return reply }
                if ["jobs", "cancel", "select", "views", "window"].contains(request.command) {
                    throw Problem.message("No active writer for this workspace. Open the app or start a job.")
                }
                return await CommandService(library: library, instance: UUID(), owner: "reader").handle(request)
            }
            let reads = ["show", "versions", "diff", "list", "locate", "context", "reviews", "margins", "readings", "exercise-preview", "editions", "validate", "storage", "receipt", "history", "discover", "models", "usage", "trace"]
            if reads.contains(request.command) && !(request.command == "discover" && arguments.contains("--keep")) {
                return await CommandService(library: library, instance: UUID(), owner: "reader").handle(request)
            }
            guard let lease = try Writer(library: library) else { return try Writer.forward(request, to: library) }
            defer { withExtendedLifetime(lease) {} }
            _ = try library.reconcile()
            let service = CommandService(library: library, instance: lease.instance)
            guard ["run", "calculate", "fix-build", "ask", "lean-goals", "backup", "import", "interpret", "suggest", "predict", "transcribe", "exchange", "working", "discover", "material", "merge"].contains(request.command) else {
                return await service.handle(request)
            }
            let job = CommandJob(service, request)
            try lease.serve { await job.control($0) }
            let interrupts = [SIGINT, SIGTERM, SIGHUP].map { code in
                signal(code, SIG_IGN)
                let source = DispatchSource.makeSignalSource(signal: code, queue: .global())
                source.setEventHandler { Task { await job.stop() } }
                source.resume()
                return source
            }
            defer { interrupts.forEach { $0.cancel() } }
            return await job.run()
        } catch { return Reply.failure(error, operation: operation) }
    }
}
