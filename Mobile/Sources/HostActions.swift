import SwiftUI

@MainActor @Observable
final class WorkProgress {
    var phase = "Saving question…"
    var model: String?
    private(set) var answer = ""
    private var pending = ""
    private var updated = Date.distantPast

    func preview(_ text: String) { answer = text }

    func observe(_ event: HostEvent) {
        switch event {
        case .progress(let text): phase = text
        case .model(let choice): model = choice.label
        case .delta(let text):
            pending += text
            if Date().timeIntervalSince(updated) >= 0.25 {
                answer = pending
                updated = .now
            }
        }
    }
}

extension MobileWorkspace {
    func saveQuestion(_ record: Record, base: String?, question: Turn) async throws -> Saved {
        guard !busy, let workspace = folder?.id else { throw HostFailure.busy }
        guard var chat = record.content.conversation, question.isSavedQuestion, question.chatID == record.id else {
            throw HostFailure.stale
        }
        if let saved = state.current[record.id], saved.revision == base,
           saved.record.content.conversation?.turns.contains(where: { $0.matchesDraft(question) }) == true { return saved }
        guard !chat.turns.contains(where: { $0.id == question.id }),
              link.directory?.answering?.contains(record.id) != true else { throw HostFailure.busy }
        chat.mode = question.mode
        chat.turns.append(question)
        var next = record
        next.content = .conversation(chat)
        busy = true
        defer { busy = false }
        let updated = try await disk.save(next, base: base)
        guard folder?.id == workspace, updated.folder.id == workspace,
              let saved = updated.state.current[record.id] else { throw HostFailure.stale }
        accept(updated)
        return saved
    }

    func submit(_ draft: Turn, in chat: Saved, fullAccess: Bool, progress: WorkProgress) async throws -> Saved {
        guard let id = folder?.id, services?.model != nil, draft.isSavedQuestion,
              chat.record.content.conversation?.turns.contains(where: { $0.matchesDraft(draft) }) == true else { throw HostFailure.stale }
        let question = HostQuestion(chat: chat.id, base: chat.revision, goal: chat.record.goals.first,
                                    text: draft.question, mode: draft.mode, selection: draft.passage,
                                    companions: draft.companions ?? [], sketch: draft.sketch,
                                    fullAccess: fullAccess && services?.fullAccess == true, model: link.override, draft: draft.id)
        progress.phase = "Sending to " + link.name
        let saved = try await link.perform(HostWork(id: draft.id, workspace: id, action: .ask(question))) { event in
            await progress.observe(event)
        }
        guard folder?.id == id, saved.record.content.conversation?.turns.contains(where: { $0.id == draft.id && !$0.isSavedQuestion }) == true else {
            throw HostFailure.incomplete
        }
        return saved
    }

    func runOnMac(_ item: Saved, progress: WorkProgress) async throws -> Saved {
        guard let id = folder?.id, services?.calculations == true else { throw HostFailure.offline }
        let run = HostProject(item: item.id, revision: item.revision)
        progress.phase = "Sending to " + link.name
        let receipt = try await link.perform(HostWork(workspace: id, action: .execute(run))) { event in
            await progress.observe(event)
        }
        guard folder?.id == id, case .result(let result) = receipt.record.content,
              result.input?.record == item.id, result.input?.revision == item.revision else { throw HostFailure.stale }
        return receipt
    }
}

struct RunOnMac: View {
    @Environment(MobileWorkspace.self) private var workspace
    @Environment(ReadingPath.self) private var path
    @State private var progress = WorkProgress()
    @State private var request: Task<Void, Never>?
    @State private var issue: String?
    let item: Saved
    let language: Project.Kind

    private var action: String {
        switch language {
        case .manuscript: "Build PDF on Mac"
        case .lean: "Check proof on Mac"
        default: "Run on Mac"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let request {
                HStack {
                    ProgressView()
                    Text(progress.phase)
                    Spacer()
                    Button("Stop", role: .cancel) { request.cancel() }
                }
            } else {
                Button(action, systemImage: "desktopcomputer") { start() }.buttonStyle(ActionStyle())
                Subtitle(language == .manuscript
                         ? "The PDF and build report will return to Results."
                         : "Approve the current code on the host Mac. The result will sync back here.")
            }
            if let issue { Text(issue).foregroundStyle(Theme.warning) }
        }.onDisappear { request?.cancel() }
    }

    private func start() {
        guard request == nil else { return }
        issue = nil
        request = Task {
            defer { request = nil }
            do {
                let receipt = try await workspace.runOnMac(item, progress: progress)
                try Task.checkCancellation()
                path.pages.append(.record(receipt.id))
            } catch { if !Task.isCancelled { issue = error.localizedDescription } }
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
extension MobileWorkspace {
    static var hostCheck: URL? {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("--formalith-demo"), args.dropLast().last == "--formalith-check-host",
              let raw = args.last, let uuid = UUID(uuidString: raw) else { return nil }
        return URL.cachesDirectory.appendingPathComponent("Formalith-host-" + uuid.uuidString, isDirectory: true)
    }

    func checkMac(_ request: URL) async {
        var report = [String: String]()
        do {
            let file = request.appendingPathComponent("invite")
            let invite = try String(contentsOf: file, encoding: .utf8)
            try FileManager.default.removeItem(at: file)
            report["step"] = "pair"
            let pad = UIDevice.current.userInterfaceIdiom == .pad
            guard let ticket = PairingCode(invite) else { throw NearbyFailure.pairing }
            defer { try? link.forget() }
            guard try await connect(ticket, fromHome: true) == .opened,
                  let space = link.spaces.first, folder?.id == space.id else { throw HostFailure.unavailable }
            guard let script = state.records(.python).first else { throw HostFailure.stale }
            report["step"] = "save offline"
            link.suspend()
            report["step"] = "local callback"
            let (_, grant) = try await PlanCallback().receive(host: UUID(), prior: nil, timeout: .seconds(10)) { page, cancel in
                let params = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems
                guard let base = params?.first(where: { $0.name == "redirect_uri" })?.value,
                      let state = params?.first(where: { $0.name == "state" })?.value,
                      let callback = URL(string: base + "?state=" + state + "&code=fixture&client_id=oaiapp_test")
                else { throw PlanError.callback }
                Task {
                    do { _ = try await URLSession.shared.data(from: callback) }
                    catch { cancel() }
                }
            }
            guard grant.client == "oaiapp_test", let selection = plan.choice else { throw PlanError.callback }
            report["step"] = "independent lesson"
            let personal = Record(title: "Pairs", content: .conversation(Dialogue()))
            guard let paper = state.records(.source).first,
                  let range = ReadingRange(paper.reference(page: 1), through: 2) else { throw HostFailure.stale }
            let pages = try await disk.capture(range)
            let local = pages.draft("Count the pairs of vertices of the square.", mode: .discuss,
                                    chat: personal.id, sketch: nil, previous: nil)
            let pending = try await saveQuestion(personal, base: nil, question: local)
            let direct = try await submitDirect(local, in: pending, using: selection, progress: WorkProgress())
            report["plan"] = direct.revision
            let chat = Record(title: "Combinations", content: .conversation(Dialogue()))
            let turn = pages.draft("How many two-element subsets of the square’s four vertices are there? Explain in one sentence. No tools.",
                                   mode: .teach, chat: chat.id, sketch: nil, previous: nil)
            let draft = try await saveQuestion(chat, base: nil, question: turn)
            report["draft"] = draft.revision
            report["step"] = "reconnect"
            link.resume()
            let deadline = ContinuousClock.now + .seconds(15)
            while !link.connected {
                guard ContinuousClock.now < deadline else { throw HostFailure.offline }
                try await Task.sleep(for: .milliseconds(50))
            }
            report["step"] = "send"
            let result = try await submit(turn, in: draft, fullAccess: false, progress: WorkProgress())
            guard result.record.content.conversation?.turns.map(\.id) == [turn.id],
                  state.current[chat.id]?.revision == result.revision else { throw HostFailure.incomplete }
            report["answer"] = result.revision
            report["step"] = "run"
            let output = try await runOnMac(script, progress: WorkProgress())
            guard state.current[output.id]?.revision == output.revision else { throw HostFailure.incomplete }
            report["result"] = output.revision
            report["step"] = "create"
            let created = try await link.create(pad ? "Tablet" : "Phone")
            try await openHosted(created)
            report["workspace"] = folder?.id.uuidString
            report["step"] = "done"
        } catch {
            report["error"] = error.localizedDescription
        }
        try? Codec.encode(report).write(to: request.appendingPathComponent("receipt.json"), options: .atomic)
    }
}
#endif
