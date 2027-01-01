import SwiftUI

struct ChatDraft: View {
    @Environment(MobileWorkspace.self) private var workspace
    @Environment(ReadingPath.self) private var path
    @Environment(\.dismiss) private var dismiss
    let draft: RecordDraft
    @State private var question = ""
    @State private var mode = TutorMode.discuss
    @State private var global = false
    @State private var sketch: Saved?
    @State private var missingDrawing = false
    @State private var drawing: SketchDraft?
    @State private var failure: String?
    @State private var discard = false
    @FocusState private var writing: Bool
    @State private var request: Task<Void, Never>?
    @State private var progress = WorkProgress()
    @State private var fullAccess = true
    @State private var committed: Saved?
    @State private var initial = false
    @State private var pairing = false
    @State private var direct = false
    @State private var fetching = false
    @State private var reading = ChatReading()
    private var usingPlan: Bool { direct && !global }

    private var continuing: Bool { draft.base != nil }
    private var prior: Saved? {
        if let committed { return committed }
        if continuing { return workspace.state.current[draft.record.id] }
        if global { return workspace.state.records(.conversation).first { $0.record.content.conversation?.workspace == true } }
        return nil
    }
    private var suggestion: String? {
        question.isEmpty && sketch == nil && request == nil ? prior?.record.content.conversation?.turns.last?.nextQuestions?.draft : nil
    }
    private var hosted: Bool { workspace.services?.model != nil }
    private var answering: Bool {
        prior.map { workspace.link.directory?.answering?.contains($0.id) == true } ?? false
    }
    private var disabled: Bool { fetching || missingDrawing || workspace.busy || question.nonempty == nil || request != nil || answering }

    private var scope: Saved? { draft.record.goals.first.flatMap { workspace.state.current[$0] } }

    var body: some View {
        NavigationStack {
            Group {
                if let drawing {
                    MobileSketchPad(draft: drawing, label: "Attach") { saved in
                        if let saved { sketch = saved; missingDrawing = false }
                        self.drawing = nil
                    }.id(drawing.id)
                } else {
                    Page(maxWidth: 720) {
                        if continuing || draft.record.content.conversation?.origin != nil {
                            Label(MathLabel.plain(draft.record.title), systemImage: "bubble.left.and.bubble.right")
                                .font(.headline).foregroundStyle(Theme.accent)
                        } else if let scope {
                            Label(MathLabel.plain(scope.record.displayTitle), systemImage: "scope").foregroundStyle(Theme.accent)
                        } else {
                            Picker("Destination", selection: $global) {
                                Text("New chat").tag(false)
                                Text("Workspace chat").tag(true)
                            }.pickerStyle(.segmented).disabled(committed != nil || request != nil)
                        }
                        Text(continuing ? "Continue the conversation" : global ? "What needs doing in \(workspace.folder?.name ?? "this workspace")?" : "What would you like to understand?")
                            .font(.system(.title2, design: .serif, weight: .semibold))
                        Panel {
                            attachmentControls
                            if missingDrawing {
                                Text("The saved drawing is unavailable. Reattach it or remove it before sending.")
                                    .font(.subheadline).foregroundStyle(Theme.warning)
                                Button("Remove missing drawing", role: .destructive) { missingDrawing = false }
                            }
                            if let sketch, let page = sketch.record.content.note?.sketch {
                                HStack {
                                    MobileSketchImage(sketch: page).frame(maxHeight: 145)
                                    Button("Remove drawing", systemImage: "xmark.circle") { self.sketch = nil }
                                        .labelStyle(.iconOnly)
                                }
                            }
                            TextField("Write a question or instruction…", text: $question, axis: .vertical)
                                .lineLimit(4...10).focused($writing)
                                .accessibilityIdentifier("chat-prompt")
                                .onKeyPress(.tab) {
                                    guard let suggestion else { return .ignored }
                                    question = suggestion
                                    return .handled
                                }
                            if let suggestion {
                                Button { question = suggestion; writing = true } label: {
                                    Label(MathLabel.plain(suggestion), systemImage: "arrow.right.to.line")
                                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                }.font(.subheadline).foregroundStyle(Theme.secondary)
                            }
                            HStack {
                                DictationButton(draft: $question) { writing = true }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                                Button(sketch == nil ? "Draw" : "Edit drawing", systemImage: "pencil.tip.crop.circle", action: draw)
                                    .frame(minHeight: 44)
                                Spacer()
                                Picker("Mode", selection: $mode) {
                                    ForEach(TutorMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                                }.labelsHidden()
                            }.font(.subheadline)
                            if !global {
                                Divider()
                                PlanControls(direct: $direct)
                            }
                            if hosted && !usingPlan {
                                if global { Divider() }
                                ViewThatFits(in: .horizontal) {
                                    HStack { modelControls }
                                    VStack(alignment: .leading, spacing: 12) { modelControls }
                                }
                            }
                        }.disabled(request != nil)
                        if let request {
                            HStack {
                                ProgressView().controlSize(.small)
                                Text(progress.model ?? progress.phase).font(.subheadline)
                                Spacer()
                                Button("Stop", role: .cancel) { request.cancel() }
                            }
                            if progress.answer.nonempty != nil { Panel { MathText(progress.answer) } }
                        } else {
                            controls
                        }
                        if let failure { Text(failure).foregroundStyle(Theme.warning) }
                    }.scrollDismissesKeyboard(.interactively)
                }
            }
            .navigationTitle(continuing ? "Reply" : "New question")
            .interactiveDismissDisabled(request != nil || question.nonempty != nil || drawing != nil)
            .sheet(isPresented: $pairing) { PairMac(fromHome: false).environment(workspace) }
            .task { await openQuestion() }
            .toolbar(drawing == nil ? .visible : .hidden, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if drawing == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close", systemImage: "xmark") {
                            if question.trimmed.isEmpty || committed?.record.content.conversation?.turns.last?.question == question {
                                dismiss()
                            } else { discard = true }
                        }.keyboardShortcut(.cancelAction).disabled(workspace.busy || request != nil)
                    }
                }
            }
            .confirmationDialog("Discard the draft?", isPresented: $discard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { dismiss() }
            }
        }
    }

    private func openQuestion() async {
        guard !initial else { return }
        initial = true
        let chat = draft.record.content.conversation
        global = chat?.workspace == true
        mode = chat?.mode ?? .discuss
        if !global && workspace.plan.connected && (!hosted || chat?.turns.last?.provider.hasPrefix("ChatGPT · ") == true) {
            direct = true
        }
        fetching = true
        defer { fetching = false }
        if continuing, let last = chat?.turns.last, last.isSavedQuestion {
            mode = last.mode
            question = last.question
            reading = last.chatReading
            if draft.prefill != nil || draft.assignment != nil || draft.practice != nil {
                failure = "This chat has an unsent question. Finish it before starting another."
            }
            if let image = last.sketch {
                do {
                    let item = try await workspace.disk.exact(image)
                    guard item.record.content.note?.sketch != nil else { throw NearbyFailure.sketch }
                    sketch = item
                } catch { missingDrawing = true }
            }
            return
        }
        if let ref = draft.practice {
            do {
                let prompt = try await workspace.disk.practiceQuestion(ref)
                reading = prompt.reading
                question = prompt.prompt
                mode = prompt.mode
            } catch { failure = error.localizedDescription }
            return
        }
        if let entry = draft.assignment {
            guard let origin = chat?.origin, let step = origin.block,
                  let discussion = try? CourseDiscussion(goal: origin.record, step: step, in: workspace.state),
                  discussion.record.id == draft.record.id, discussion.step.assignments?.contains(entry) == true,
                  let part = entry.part(after: chat?.turns ?? [], in: workspace.state) else {
                failure = "Check the reading list and its edition before starting this section."
                return
            }
            do {
                reading = try await workspace.disk.assignedReading(part)
                question = part.question
                mode = .teach
            } catch { failure = error.localizedDescription }
            return
        }
        question = draft.prefill ?? ""
        if let id = draft.following, let turn = chat?.turns.first(where: { $0.id == id }) {
            reading = turn.chatReading
        } else if let origin = chat?.origin, let step = origin.block,
                  let discussion = try? CourseDiscussion(goal: origin.record, step: step, in: workspace.state),
                  discussion.record.id == draft.record.id {
            reading = discussion.reading
        }
        if let passage = reading.passage, reading.excerpt == nil, passage.region == nil {
            do { reading.excerpt = try await workspace.disk.courseExcerpt(passage) }
            catch { failure = error.localizedDescription }
        }
    }

    private var nextRange: ReadingRange? {
        guard !global, committed == nil, draft.prefill == nil, question.nonempty == nil, sketch == nil,
              let turn = draft.record.content.conversation?.turns.last,
              reading.references.isEmpty || reading == turn.chatReading else { return nil }
        return turn.nextPages(in: workspace.state)
    }

    private var imageChoices: [ReadingRange] {
        guard let source = reading.passage, reading.companions.isEmpty, draft.following == nil,
              draft.record.content.conversation?.turns.last?.isSavedQuestion != true,
              let item = workspace.state.current[source.record],
              workspace.state.conflicts[item.id] == nil, workspace.state.waiting[item.id] == nil else { return [] }
        let limit = draft.record.readingLimit(for: source, in: workspace.state)
        return ReadingRange.choices(from: source, in: item, within: limit)
    }

    @ViewBuilder private var attachmentControls: some View {
        if fetching {
            ProgressView("Opening reading")
        } else {
            if !reading.references.isEmpty || reading.excerpt != nil {
                AttachedReading(reading: $reading)
            }
            if let range = nextRange {
                Button("Continue with \(range.label)", systemImage: "book.pages") { select(range) }
                    .accessibilityHint("Prepare an editable question without sending")
            } else if !imageChoices.isEmpty {
                Menu("Use page images", systemImage: "doc.richtext") {
                    ForEach(imageChoices, id: \.pages.upperBound) { range in
                        Button(range.label) { select(range) }
                    }
                }
            }
        }
    }

    private func select(_ range: ReadingRange) {
        guard !fetching, request == nil else { return }
        writing = false
        fetching = true
        failure = nil
        Task {
            defer { fetching = false }
            do {
                let pages = try await workspace.disk.capture(range)
                reading = pages
                if question.nonempty == nil || (draft.base == nil && question == draft.prefill) {
                    question = range.question
                    mode = .teach
                }
            } catch { failure = error.localizedDescription }
        }
    }

    private func draw() {
        writing = false
        if let sketch {
            Task {
                do { drawing = try await workspace.disk.drawing(for: sketch) }
                catch { failure = error.localizedDescription }
            }
        } else { drawing = workspace.newDrawing(goal: scope?.id, origin: scope?.ref) }
    }

    @ViewBuilder private var modelControls: some View {
        HostModelMenu(link: workspace.link)
        Spacer(minLength: 0)
        if workspace.services?.fullAccess == true {
            Menu {
                Button("Full access") { fullAccess = true }
                Button("Scoped") { fullAccess = false }
            } label: {
                Label(fullAccess ? "Full access" : "Scoped", systemImage: fullAccess ? "lock.open" : "lock")
            }
        } else { Label("Scoped", systemImage: "lock").foregroundStyle(Theme.secondary) }
    }

    @ViewBuilder private var controls: some View {
        if answering { Subtitle("The Mac is already answering in this chat. Your draft stays here.") }
        else if usingPlan {
            HStack {
                Button("Save for later") { submit(send: false) }
                Spacer()
                Button(workspace.plan.limitReached ? "Try again" : "Send", systemImage: "arrow.up") { submit(send: true) }
                    .buttonStyle(ActionStyle(.primary)).keyboardShortcut(.return, modifiers: .command)
                    .disabled(workspace.plan.choice == nil || workspace.plan.working || !reading.supportsPlan)
            }.disabled(disabled)
        } else if hosted {
            Subtitle("Uses Codex on \(workspace.link.name). " + (workspace.services?.review == true
                     ? "Changes go to Review. " : "") + "Code runs require approval on that Mac.")
            HStack {
                Button("Save for later") { submit(send: false) }
                Spacer()
                Button("Send", systemImage: "arrow.up") { submit(send: true) }.buttonStyle(ActionStyle(.primary))
                    .keyboardShortcut(.return, modifiers: .command)
            }.disabled(disabled)
        } else {
            Subtitle(workspace.fromMac
                    ? "Save here now. Your question syncs when the Mac reconnects. Sending is always your choice."
                    : "Save a question on this device, or connect to a Mac to send it through Codex.")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 15) { offlineActions }
                VStack(alignment: .leading, spacing: 12) { offlineActions }
            }
        }
    }

    @ViewBuilder private var offlineActions: some View {
        Button("Save question") { submit(send: false) }.buttonStyle(ActionStyle(.primary)).disabled(disabled)
        Button(workspace.link.paired ? "Devices" : "Connect to Mac", systemImage: "desktopcomputer") { pairing = true }
    }

    private func submit(send: Bool) {
        guard !disabled, let text = question.nonempty else { return }
        writing = false
        failure = nil
        progress = WorkProgress()
        let previous = prior
        let selection = send && usingPlan ? workspace.plan.choice : nil
        guard !send || !usingPlan || selection != nil else { failure = PlanError.credentials.localizedDescription; return }
        if continuing && committed == nil && draft.base != previous?.revision {
            failure = "This chat changed. Check the latest messages before replying."
            return
        }
        var record = previous?.record ?? draft.record
        if previous == nil && record.content.conversation?.origin == nil {
            record.title = global ? "Workspace chat" : Dialogue.initialTitle(text)
            record.content = .conversation(Dialogue(workspace: global ? true : nil, mode: mode))
        }
        let turn = reading.draft(text, mode: mode, chat: record.id, sketch: sketch?.ref,
                                 previous: record.content.conversation?.turns.last)
        request = Task {
            defer { request = nil }
            do {
                let saved = try await workspace.saveQuestion(record, base: previous?.revision, question: turn)
                committed = saved
                let final: Saved
                if let selection {
                    final = try await workspace.submitDirect(turn, in: saved, using: selection, progress: progress)
                } else if send {
                    final = try await workspace.submit(turn, in: saved, fullAccess: fullAccess, progress: progress)
                } else { final = saved }
                dismiss()
                if path.pages.last != .record(final.id) { path.pages.append(.record(final.id)) }
            } catch {
                if committed != nil, let current = workspace.state.current[record.id],
                   current.record.content.conversation?.turns.contains(where: { $0.id == turn.id && !$0.isSavedQuestion }) == true {
                    dismiss()
                    if path.pages.last != .record(current.id) { path.pages.append(.record(current.id)) }
                } else {
                    let saved = committed == nil ? "" : "Question saved. "
                    failure = saved + (Task.isCancelled ? "Stopped." : error.localizedDescription)
                }
            }
        }
    }
}

private struct AttachedReading: View {
    @Binding var reading: ChatReading
    @State private var expanded = false

    private var title: String {
        if let range = reading.range, reading.excerpt == nil { return range.label }
        let location = reading.passage?.locator.nonempty.map { " · " + $0 } ?? ""
        let count = reading.images.filter { $0.region?.snapshot != nil }.count
        let suffix = count == 0 ? "" : count == 1 ? " · 1 image" : " · \(count) images"
        return (reading.excerpt == nil ? "Course reading" : "Attached passage") + location + suffix
    }

    var body: some View {
        DisclosureGroup(title, isExpanded: $expanded) {
            if let excerpt = reading.excerpt { MathText(excerpt) }
            ForEach(reading.images, id: \.self) { page in
                if let digest = page.region?.snapshot {
                    AttachedPage(digest: digest, caption: page.locator).id(digest)
                } else { Text(page.locator).font(.subheadline) }
            }
            Button("Remove reading", role: .destructive) { reading = ChatReading() }
        }
        if !reading.supportsPlan {
            Subtitle("Ask through your Mac, attach page images or remove this reading to ask without it.")
        }
    }
}

private struct AttachedPage: View {
    @Environment(MobileWorkspace.self) private var workspace
    @Environment(\.colorScheme) private var scheme
    let digest: String
    let caption: String
    @State private var image: UIImage?
    @State private var unavailable = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(caption).font(.caption).foregroundStyle(Theme.secondary)
            if let image {
                let page = Image(uiImage: image).resizable().scaledToFit()
                if scheme == .dark { page.colorInvert().hueRotation(.degrees(180)) } else { page }
            } else if unavailable { Subtitle("Image unavailable. Reopen the original page.") }
            else { ProgressView() }
        }
        .task(id: digest) {
            if let data = try? await workspace.disk.data(digest), let preview = UIImage(data: data) {
                image = preview
            } else { unavailable = true }
        }
    }
}
