import SwiftUI
import Providers

struct PassageActions: View {
    let perform: (PassageAction) -> Void
    let clear: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                ForEach([PassageAction.why, .define, .prove, .formalize], id: \.self) { action in
                    Button(action.rawValue) { perform(action) }
                }
                commands
                close
            }.fixedSize()
            HStack(spacing: 6) {
                Button("Why?") { perform(.why) }
                commands
                close
            }
        }.controlSize(.small)
    }

    private var commands: some View {
        Menu("Selection") {
            ForEach(PassageAction.allCases, id: \.self) { action in
                if action == .annotate { Divider() }
                Button(action.rawValue) { perform(action) }
            }
        }.fixedSize().help("Selection actions")
    }

    private var close: some View { Glyph("Clear selection", "xmark", action: clear) }
}

struct SelectionTools: View {
    @EnvironmentObject var desk: Desk
    let ref: Reference

    var body: some View {
        HStack {
            Button("Ask") { desk.perform(.ask, on: ref) }
            Spacer(minLength: 0)
            PassageActions(perform: { desk.perform($0, on: ref) }, clear: { desk.highlight = nil })
        }.padding(.horizontal, 10).frame(height: 36).background(Color.chalk)
    }
}

struct PassagePopover: View {
    @EnvironmentObject private var desk: Desk
    let prompt: PassagePrompt
    @State private var text: String
    @State private var task: Task<Void, Never>?
    @State private var response: ShortReply?
    @State private var failure = ""
    @State private var saved = false
    @State private var requestID: UUID?
    @FocusState private var editing: Bool

    init(_ prompt: PassagePrompt) {
        self.prompt = prompt
        _text = State(initialValue: prompt.intent.prompt)
    }

    private var reference: Reference { prompt.reference }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(prompt.intent == .ask ? "Ask about selection" : prompt.intent.rawValue).font(.headline)
                Spacer()
                Glyph("Close", "xmark") { desk.passagePrompt = nil }.keyboardShortcut(.cancelAction)
            }
            Text(mathLabel: reference.quote.nonempty ?? "Selected region").lineLimit(3).font(.callout)
                .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).tableSurface(8)
            if let response {
                ScrollView {
                    MathPaper(response.text, size: 14)
                }.frame(height: 212)
                UsageLine(value: UsageTotals(response.usage), scope: response.usage.material, request: response.usage.id)
                HStack {
                    Text([response.execution.model, response.execution.effort].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).lineLimit(1)
                    Spacer()
                    Button(saved ? "Saved" : "Keep annotation") { keep(response) }.disabled(saved)
                }
            } else {
                TextField("What would you like to understand?", text: $text, axis: .vertical)
                    .lineLimit(2...5).textFieldStyle(.roundedBorder).focused($editing).disabled(task != nil)
                    .onSubmit { ask() }
                Text(AgentOptions.load().route == .codexChatGPT ?
                    "Here uses Codex with just this selection. No tools or edits." :
                    "Here sends this selection to the paid API. No tools or edits.").font(.caption).foregroundStyle(.secondary)
            }
            if !failure.isEmpty { Text(failure).font(.callout).foregroundStyle(Color.rust).textSelection(.enabled) }
            HStack(spacing: 8) {
                if task != nil {
                    ProgressView().controlSize(.small)
                    Text("Reading selection…")
                    Spacer()
                    Button("Stop") { stop() }
                } else {
                    if response == nil {
                        Button("Ask here") { ask() }.disabled(text.trimmed.isEmpty).buttonStyle(.borderedProminent)
                    } else {
                        Button("Ask again") { response = nil; saved = false; editing = true }
                    }
                    let chats = desk.state.records(.conversation, goal: desk.goal)
                    Menu("In chat") {
                        ForEach(chats) { target in
                            Button {
                                do {
                                    try desk.preparePassage(reference, text: text, mode: prompt.intent.mode, in: target)
                                    desk.passagePrompt = nil
                                } catch { failure = error.localizedDescription }
                            } label: {
                                if desk.activeChat == target.id { Label(MathLabel.plain(target.title), systemImage: "checkmark") }
                                else { Text(mathLabel: target.title) }
                            }
                        }
                    }.disabled(chats.isEmpty).fixedSize()
                    Button("Linked chat") {
                        desk.passagePrompt = nil
                        desk.explore(reference, question: text, mode: prompt.intent.mode)
                    }
                }
            }
        }.padding(16).frame(width: 382)
            .onAppear { editing = true }
            .onDisappear { stop() }
    }

    private func stop() {
        requestID = nil
        task?.cancel()
        task = nil
    }

    private func ask() {
        guard let library = desk.library, !text.trimmed.isEmpty, task == nil else { return }
        var options = AgentOptions.load()
        options.applyModels(workspace: library.id, chat: desk.activeChat,
                            project: desk.state.current[reference.record]?.record.content.project != nil ? reference.record : nil,
                            goal: desk.modelGoal)
        let input = PassageReply(library: library, source: reference, question: text,
                                 goal: desk.modelGoal, options: options, excluded: desk.excludedContext)
        failure = ""
        let id = UUID()
        requestID = id
        task = Task {
            defer { if requestID == id { task = nil } }
            do {
                let answer = try await input.request().complete(timeout: .seconds(90), maxBytes: 8_000)
                guard !Task.isCancelled, requestID == id, library === desk.library else { return }
                response = answer
                AccountModels.shared.refresh(force: true)
            } catch {
                if requestID == id { failure = error.localizedDescription }
            }
        }
    }

    private func keep(_ result: ShortReply) {
        do {
            let mark = Annotation(passage: reference, question: text, answer: result.text)
            let record = Record(title: text.clipped(85), content: .annotation(mark), goals: desk.goal.map { [$0] } ?? [])
            _ = try desk.add(record, author: "Agent · " + result.execution.model, navigate: false)
            saved = true
        } catch { failure = error.localizedDescription }
    }
}
