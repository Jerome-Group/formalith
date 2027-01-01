import SwiftUI

struct ReadingExcerpt: Identifiable {
    let id = UUID()
    let record: UUID
    let revision: String
    let title: String
    let text: String
    let sketch: Saved?
    let origin: Reference
    let prompt: String

    init(_ saved: Saved, text: String, page: String? = nil, origin: Reference? = nil, prompt: String = "") {
        record = saved.id
        revision = saved.revision
        title = [saved.title, page].compactMap { $0 }.joined(separator: " · ")
        self.text = text.trimmed
        self.origin = origin ?? saved.ref
        self.prompt = prompt
        sketch = saved.record.content.note?.sketch == nil ? nil : saved
    }
}

struct AskOnMac: View {
    private enum Field { case passage, question }
    private enum DraftAction { case save, ask(PlanChoice) }
    private struct Exchange: Identifiable {
        let turn: Turn
        let answer: NearbyReply
        let sketch: Saved?
        var id: UUID { turn.id }
    }

    @Environment(MobileWorkspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @AppStorage("learning.directions") private var directions = true
    @FocusState private var focus: Field?
    let excerpt: ReadingExcerpt
    @State private var passage: String
    @State private var editing = false
    @State private var question: String
    @State private var drawing: SketchDraft?
    @State private var expanded = false
    @State private var sketch: Saved?
    @State private var thread: [Exchange] = []
    @State private var chatID = UUID()
    @State private var savedChat: Saved?
    @State private var failure: (any Error)?
    @State private var request: Task<Void, Never>?
    @State private var pairing = false
    @State private var discarding = false
    @State private var saving = false
    @State private var replyingTo: UUID?
    @State private var direct = false
    @State private var selecting = false
    @State private var configured = false
    @State private var progress = WorkProgress()

    init(excerpt: ReadingExcerpt) {
        self.excerpt = excerpt
        _passage = State(initialValue: excerpt.text)
        _question = State(initialValue: excerpt.prompt)
        _sketch = State(initialValue: excerpt.sketch)
    }

    private var goals: [UUID] {
        guard let item = workspace.state.current[excerpt.record] else { return [] }
        return item.kind == .goal ? [item.id] : item.record.goals
    }

    private var unsaved: Bool {
        let ids = Set(savedChat?.record.content.conversation?.turns.map(\.id) ?? [])
        return thread.contains { !ids.contains($0.id) }
    }
    private func chatRecord(first question: String) -> Record {
        var record = savedChat?.record ?? Record(id: chatID, title: Dialogue.initialTitle(question),
                                                 content: .conversation(Dialogue()), goals: goals)
        var dialogue = record.content.conversation ?? Dialogue()
        let ids = Set(dialogue.turns.map(\.id))
        dialogue.turns += thread.map(\.turn).filter { !ids.contains($0.id) }
        record.content = .conversation(dialogue)
        return record
    }
    private var tooLong: Bool {
        passage.trimmed.utf8.count > NearbyQuestion.passageLimit || question.trimmed.utf8.count > NearbyQuestion.questionLimit
    }
    private var canSave: Bool { question.nonempty != nil && passage.nonempty != nil && !editing }
    private var canSend: Bool { !tooLong && canSave }
    private var suggestion: String? {
        guard question.isEmpty, !editing, sketch == nil, request == nil else { return nil }
        return thread.last?.turn.nextQuestions?.draft
    }

    private func follow(_ prompt: String, after exchange: Exchange) {
        question += (question.isEmpty ? "" : "\n") + prompt
        passage = exchange.turn.reviewedAnswer
        replyingTo = exchange.id
        focus = .question
    }

    var body: some View {
        NavigationStack {
            GeometryReader { frame in
                let wide = frame.size.width >= 820 && !textSize.isAccessibilitySize
                let split = wide && !(drawing != nil && expanded)
                HStack(spacing: 0) {
                    if split {
                        ScrollView { reading.padding(24) }
                            .scrollDismissesKeyboard(.interactively)
                            .frame(width: min(620, frame.size.width * (drawing == nil ? 0.5 : 0.36)))
                            .frame(maxHeight: .infinity, alignment: .top).background(Theme.card)
                        Divider()
                    }
                    if let drawing {
                        MobileSketchPad(draft: drawing, label: "Attach") { saved in
                            if let saved { sketch = saved }
                            self.drawing = nil
                            expanded = false
                        }.id(drawing.id)
                    } else {
                        discussion(split: split, compact: frame.size.height < 390)
                    }
                }
                #if DEBUG
                .onAppear {
                    let args = ProcessInfo.processInfo.arguments
                    if args.contains("--formalith-audit"), args.contains("--formalith-pair") { pairing = true }
                    if args.contains("--formalith-demo"), args.contains("--formalith-ink-question") {
                        drawing = workspace.newDrawing(goal: goals.first, origin: excerpt.origin)
                        drawing?.drawing = MobileDisk.paletteSample
                    }
                }
                #endif
                .toolbar(drawing == nil || wide ? .visible : .hidden, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        if drawing == nil {
                            Button("Close", systemImage: "xmark") { close() }
                                .keyboardShortcut(.cancelAction).disabled(request != nil)
                        } else if wide {
                            Button(expanded ? "Show passage" : "Expand drawing",
                                   systemImage: expanded ? "sidebar.left" : "arrow.up.left.and.arrow.down.right") { expanded.toggle() }
                        }
                    }
                    if drawing == nil {
                        ToolbarItem(placement: .primaryAction) {
                            if workspace.nearbySession != nil {
                                Menu {
                                    Text("The Mac checks the code when you send.")
                                    Button("Use another code") { showPairing() }
                                    Button("Forget code", role: .destructive) { workspace.nearbySession = nil; failure = nil }
                                } label: { Label("Mac connection", systemImage: "desktopcomputer") }
                                .disabled(request != nil)
                            }
                        }
                    }
                }
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle(drawing == nil ? "Ask about this" : "Handwritten work")
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled(drawing != nil || request != nil || unsaved || !question.isEmpty)
        .onDisappear { request?.cancel() }
        .sheet(isPresented: $pairing) { PairMac() }
        .sheet(isPresented: $selecting) {
            NavigationStack {
                Page(maxWidth: 610) {
                    PlanControls(direct: $direct)
                    if !direct {
                        if case .host = workspace.tutor { HostModelMenu(link: workspace.link) }
                        Subtitle("The Mac route uses Codex through your paired Mac. ChatGPT plan can answer here without the Mac.")
                    }
                }
                .navigationTitle("Send via").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { selecting = false }.keyboardShortcut(.cancelAction) }
            }.presentationDetents([.medium, .large]).environment(workspace)
        }
        .task {
            guard !configured else { return }
            configured = true
            direct = workspace.plan.connected && workspace.tutor == nil
            if direct && workspace.plan.models.isEmpty && !workspace.plan.working {
                do { try await workspace.plan.refresh() }
                catch { if !Task.isCancelled { failure = error } }
            }
        }
        .confirmationDialog("Close without saving?", isPresented: $discarding, titleVisibility: .visible) {
            if canSave {
                Button("Save question in Chats") { persist(.save) }.disabled(workspace.busy)
            } else if unsaved && question.nonempty == nil {
                Button("Save in Chats and close") { saveChat(closeAfter: true) }.disabled(workspace.busy)
            }
            Button("Discard unsaved messages", role: .destructive) { dismiss() }
            Button("Keep writing", role: .cancel) { }
        } message: { Text("Sketches already saved in Notes will stay there.") }
    }

    private func close() {
        if unsaved || !question.trimmed.isEmpty && question != excerpt.prompt || (editing && passage != excerpt.text) {
            discarding = true
        } else { dismiss() }
    }

    private func showPairing() { focus = nil; pairing = true }

    private var reading: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label(replyingTo != nil ? "Earlier reply" : passage == excerpt.text ? "Passage" : "Edited passage",
                      systemImage: "text.quote").font(.subheadline.weight(.medium)).foregroundStyle(Theme.accent)
                Spacer()
                if passage != excerpt.text {
                    Button("Reset") { passage = excerpt.text; replyingTo = nil; editing = false; focus = nil }
                        .font(.subheadline).frame(minHeight: 44)
                }
                Button(editing ? "Preview" : "Edit", systemImage: editing ? "doc.richtext" : "pencil") {
                    editing.toggle()
                    focus = editing ? .passage : nil
                }.font(.subheadline).frame(minHeight: 44)
            }.disabled(request != nil)
            Text(mathLabel: excerpt.title).font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            if editing || passage.trimmed.isEmpty {
                TextField("Type or paste the passage", text: $passage, axis: .vertical)
                    .font(.body.monospaced()).lineLimit(4...12).focused($focus, equals: .passage)
                    .accessibilityLabel("Passage").disabled(request != nil)
            } else { MathText(passage) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func discussion(split: Bool, compact: Bool) -> some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if !split {
                            reading.padding(.horizontal, 17).padding(.bottom, 19).padding(.top, 5)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 17)).id("passage")
                        }
                        if thread.isEmpty && !editing && question.isEmpty && focus == nil && !compact {
                            starters(split: split)
                        }
                        ForEach(thread) { exchange in reply(exchange).id(exchange.id) }
                        if direct && request != nil && !progress.answer.isEmpty {
                            MathText(progress.answer).id("progress")
                        }
                        if !thread.isEmpty {
                            Button(unsaved ? "Save in Chats" : "Saved in Chats", systemImage: unsaved ? "bubble.left" : "checkmark") {
                                saveChat(closeAfter: false)
                            }.buttonStyle(ActionStyle()).disabled(!unsaved || workspace.busy || request != nil)
                        }
                    }
                    .frame(maxWidth: 710, alignment: .leading).padding(split ? 24 : 15).frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: thread.last?.id) { _, id in
                    if let id { scroll.scrollTo(id, anchor: .top) }
                }
                .onChange(of: replyingTo) { _, value in
                    if value != nil && !split { scroll.scrollTo("passage", anchor: .top) }
                }
            }
            composer(compact: compact)
                .frame(maxWidth: 750).padding(.horizontal, split ? 20 : 12).padding(.vertical, compact ? 4 : 10)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func starters(split: Bool) -> some View {
        let heading = passage.matches(of: #/(?m)^#{1,4}[ \t]+([^\n]{3,56})$/#).first.map { String($0.1) }
        let name = heading.flatMap { $0.contains(where: { "$\\[*".contains($0) }) ? nil : $0 }
        return VStack(alignment: .leading, spacing: 4) {
            if split {
                Text("What would you like to understand?").font(.system(.title2, design: .serif, weight: .semibold))
                    .padding(.bottom, 16).padding(.top, 20)
            }
            starter(name.map { "Explain “\($0)”" } ?? "Explain the main idea", "lightbulb",
                    "Start from the definitions and explain the main idea in this passage.")
            Divider()
            starter("Show a worked example", "function", "Show this in a small example, keeping the notation of the passage.")
            Divider()
            starter("Check my work", "checkmark.circle", "Check my work against the passage. Point out the first gap and let me fix it.")
        }.padding(.horizontal, split ? 0 : 8)
    }

    private func starter(_ label: String, _ icon: String, _ text: String) -> some View {
        Button { question = text; focus = .question } label: {
            HStack {
                Image(systemName: icon).foregroundStyle(Theme.accent).frame(width: 24)
                Text(label).font(.subheadline).multilineTextAlignment(.leading)
                Spacer()
                Image(systemName: "arrow.up.left").font(.caption).foregroundStyle(Theme.secondary)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func reply(_ exchange: Exchange) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            MathText(exchange.turn.question).padding(13).background(Theme.control, in: RoundedRectangle(cornerRadius: 13))
            if let page = exchange.sketch?.record.content.note?.sketch {
                MobileSketchImage(sketch: page).frame(maxHeight: 180)
            }
            MathText(parts: [MathPart(lesson: exchange.turn.reviewedAnswer)])
            Subtitle([exchange.turn.provider, exchange.answer.effort].compactMap { $0 }.joined(separator: " · "))
            if let value = exchange.answer.usage { CostDisclosure(value: value, saved: exchange.turn.usage != nil) }
            if directions, let options = exchange.turn.nextQuestions {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Where next?").font(.subheadline.weight(.medium)).foregroundStyle(Theme.secondary)
                    ForEach(Array(options.directions.enumerated()), id: \.offset) { index, prompt in
                        Divider()
                        Button {
                            follow(prompt, after: exchange)
                        } label: {
                            Label(MathLabel.plain(prompt), systemImage: "arrow.up.left").multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(request != nil)
                            .accessibilityIdentifier("next-question-\(index)")
                    }
                }
            }
        }.padding(.vertical, 6)
    }

    private func composer(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 9) {
            if let failure {
                Text(failure.localizedDescription).font(.footnote).foregroundStyle(Theme.warning)
            }
            if tooLong {
                Label(NearbyFailure.length.localizedDescription, systemImage: "exclamationmark.circle")
                    .foregroundStyle(Theme.warning).font(.footnote)
            }
            VStack(alignment: .leading, spacing: 7) {
                if let sketch, let page = sketch.record.content.note?.sketch {
                    HStack {
                        Button { editDrawing(sketch) } label: {
                            HStack {
                                MobileSketchImage(sketch: page).frame(width: 65, height: 45)
                                Text("Edit drawing").font(.subheadline)
                            }
                        }
                        Spacer()
                        Button("Remove drawing", systemImage: "xmark.circle") { self.sketch = nil }.labelStyle(.iconOnly)
                            .frame(width: 44, height: 44)
                    }.disabled(request != nil)
                }
                TextField("Ask about the passage…", text: $question, axis: .vertical)
                    .lineLimit(compact ? 1...2 : 2...5).focused($focus, equals: .question)
                    .accessibilityLabel("Question").accessibilityIdentifier("passage-question")
                    .disabled(request != nil).padding(.horizontal, 4)
                    .onKeyPress(.tab) {
                        guard let suggestion, let last = thread.last else { return .ignored }
                        follow(suggestion, after: last)
                        return .handled
                    }
                if let suggestion, let last = thread.last, !compact && focus == nil {
                    Button { follow(suggestion, after: last) } label: {
                        Label(MathLabel.plain(suggestion), systemImage: "arrow.right.to.line")
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }.font(.subheadline).foregroundStyle(Theme.secondary)
                }
                HStack(spacing: 14) {
                    if let request {
                        ProgressView(saving ? "Saving question…" : direct ? progress.model ?? progress.phase : "Asking on Mac…")
                            .font(.subheadline)
                        Spacer()
                        Button("Stop", role: .cancel) { request.cancel() }
                    } else {
                        DictationButton(draft: $question) { focus = .question }
                            .labelStyle(.iconOnly).frame(width: 44, height: 44).contentShape(Rectangle())
                        if sketch == nil {
                            Button {
                                focus = nil
                                drawing = workspace.newDrawing(goal: goals.first, origin: excerpt.origin)
                            } label: {
                                Label("Draw", systemImage: "pencil.tip.crop.circle")
                                    .frame(minHeight: 44).contentShape(Rectangle())
                            }.accessibilityLabel("Write or draw")
                        }
                        Spacer(minLength: 0)
                        if direct || workspace.tutor != nil {
                            let ready = canSend && (!direct || (workspace.plan.choice != nil && !workspace.plan.working))
                            Button {
                                if direct {
                                    if let selection = workspace.plan.choice { persist(.ask(selection)) }
                                } else if let session = workspace.tutor { submit(session) }
                            } label: {
                                Image(systemName: "arrow.up").font(.headline.bold())
                                    .frame(width: 42, height: 42).foregroundStyle(ready ? Theme.onAccent : Theme.secondary)
                                    .background(ready ? Theme.accent : Theme.control, in: Circle())
                            }.buttonStyle(.plain).disabled(!ready).accessibilityLabel("Send question")
                        } else if canSave {
                            Button("Pair to send", systemImage: "qrcode.viewfinder") { showPairing() }.labelStyle(.iconOnly).frame(minHeight: 44)
                                .accessibilityLabel("Pair to send")
                            Button("Save") { persist(.save) }.buttonStyle(ActionStyle(.primary))
                                .disabled(workspace.busy).accessibilityLabel("Save question in Chats")
                        } else {
                            Button("Pair to send") { showPairing() }.buttonStyle(ActionStyle(.primary))
                        }
                    }
                }.font(.subheadline.weight(.medium))
            }
            .padding(.horizontal, 12).padding(.top, compact ? 8 : 15).padding(.bottom, 8)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 21))
            .overlay(RoundedRectangle(cornerRadius: 21).strokeBorder(Theme.border))
            .shadow(color: .black.opacity(0.05), radius: 7, y: 2)
            if workspace.plan.connected {
                Button {
                    focus = nil
                    selecting = true
                } label: {
                    Label(direct ? workspace.plan.selectedModel?.label ?? "Choose model" : workspace.link.model?.label ?? "Ask on Mac",
                          systemImage: "chevron.up.chevron.down").font(.subheadline.weight(.medium))
                }.disabled(request != nil)
                if direct {
                    PlanUsage()
                    if !compact && focus == nil && !workspace.plan.limitReached {
                        Text("Sends this passage, question, any sketch and up to six earlier exchanges. Saves the conversation in Chats.")
                            .font(.footnote).foregroundStyle(Theme.secondary)
                    }
                }
            } else if request == nil {
                if case .host = workspace.tutor { HostModelMenu(link: workspace.link).font(.subheadline) }
                PlanControls(direct: $direct)
            }
            if !compact && !direct && focus == nil {
                Text(workspace.tutor == nil
                     ? "You can save questions and drawings before pairing."
                     : sketch == nil
                     ? "Only the passage and your question go to Codex through your Mac."
                     : "Codex sees the passage, question and sketch image. Editable strokes stay in Notes.")
                    .font(.footnote).foregroundStyle(Theme.secondary).padding(.horizontal, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func editDrawing(_ item: Saved) {
        focus = nil
        Task {
            do { drawing = try await workspace.disk.drawing(for: item) }
            catch { failure = error }
        }
    }

    private func saveChat(closeAfter: Bool) {
        guard unsaved, let first = thread.first else { return }
        let record = chatRecord(first: first.turn.question)
        let base = savedChat?.revision
        Task {
            if await workspace.run({ try await workspace.disk.save(record, base: base) }) {
                savedChat = workspace.state.current[chatID]
                if closeAfter && !unsaved { dismiss() }
            } else { failure = Problem.message(workspace.alert ?? "The workspace is busy.") }
        }
    }

    private func persist(_ action: DraftAction) {
        guard let id = workspace.folder?.id, request == nil, canSave else { return }
        if case .save = action { saving = true }
        focus = nil
        failure = nil
        progress = WorkProgress()
        let record = chatRecord(first: thread.first?.turn.question ?? question.trimmed)
        let image = sketch
        let turn = Turn(mode: .discuss, question: question.trimmed, passage: excerpt.origin,
                        status: .finished, chatID: chatID, sketch: image?.ref, submittedExcerpt: passage.trimmed)
            .resumingDraft(record.content.conversation?.turns.last)
        request = Task {
            defer { saving = false; request = nil }
            do {
                let draft = try await workspace.saveQuestion(record, base: savedChat?.revision, question: turn)
                savedChat = draft
                guard case .ask(let selection) = action else {
                    workspace.notice = "Question saved in Chats"
                    dismiss()
                    return
                }
                try Task.checkCancellation()
                let saved = try await workspace.submitDirect(turn, in: draft, using: selection, progress: progress)
                guard workspace.folder?.id == id,
                      let reply = saved.record.content.conversation?.turns.first(where: { $0.id == turn.id }),
                      let usage = reply.usage else { throw HostFailure.incomplete }
                if saved.id != chatID { chatID = saved.id; thread = [] }
                savedChat = saved
                let result = NearbyReply(answer: reply.answer, model: usage.model ?? selection.model.display_name,
                                         effort: nil, usage: UsageTotals(usage), receivedSketch: image != nil)
                thread.append(Exchange(turn: reply, answer: result, sketch: image))
                question = ""
                sketch = nil
                replyingTo = nil
                passage = excerpt.text
            } catch { if !Task.isCancelled { failure = error } }
        }
    }

    private func submit(_ session: MacAssistant) {
        guard let id = workspace.folder?.id, request == nil, canSend else { return }
        focus = nil
        var message = NearbyQuestion(workspace: id, record: excerpt.record, revision: excerpt.revision,
                                     passage: passage.trimmed, question: question.trimmed)
        if case .host = session { message.model = workspace.link.override }
        failure = nil
        let image = sketch
        request = Task {
            defer { request = nil }
            do {
                if let preview = image?.record.content.note?.sketch?.preview {
                    message.sketchPNG = try await workspace.disk.data(preview)
                }
                if case .host = session { try await workspace.link.sync(id) }
                let result = try await session.ask(message)
                guard workspace.folder?.id == id, workspace.tutor?.identity == session.identity else { return }
                try Task.checkCancellation()
                let turn = try message.exchange(result, in: chatID, origin: excerpt.origin, sketch: image?.ref)
                thread.append(Exchange(turn: turn, answer: result, sketch: image))
                question = ""
                sketch = nil
                replyingTo = nil
                passage = excerpt.text
            } catch { if !Task.isCancelled { failure = error } }
        }
    }
}
