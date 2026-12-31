import SwiftUI
import Providers

struct AgentPane: View {
    @EnvironmentObject var desk: Desk
    @Environment(\.documentSize) private var available
    var expanded = false
    var starting = false
    @AppStorage("agent.font") private var chatSize = TextSize.conversation
    @State private var annotate = false
    @State private var preload = 12
    @State private var follow = true
    @State private var typing = false
    private var turns: [Turn] { desk.chat?.record.content.conversation?.turns ?? [] }
    private var running: Bool { desk.activeChat.flatMap { desk.activity[$0] } != nil }
    private var stream: String { desk.activeChat.flatMap { desk.streaming[$0] } ?? "" }
    private var activity: String { desk.activeChat.flatMap { desk.activity[$0] } ?? "" }
    private var original: Bool { desk.replyingTo != nil || desk.attachment.flatMap { desk.state.current[$0.record] }?.kind == .source }

    var body: some View {
        Group {
            if starting { start }
            else { discussion }
        }
            .onChange(of: desk.focusMessage, initial: true) { _, wantsFocus in
                if wantsFocus {
                    desk.focusMessage = false
                    DispatchQueue.main.async { typing = true }
                }
            }
            .onChange(of: desk.attachment) { _, updated in
                if updated != nil { typing = true; annotate = desk.replyingTo != nil }
            }
    }

    private var start: some View {
        PaperScroll(maxWidth: 685) {
            VStack(alignment: .leading, spacing: 9) {
                Brand(size: 38)
                Text("What would you like to understand?").serif(29)
                Text("Ask a question, paste an exercise or bring in a paper. You can ask for a study plan as you go.")
                    .foregroundStyle(.secondary).lineSpacing(3)
            }.padding(.top, max(0, (desk.viewport.height - 710) * 0.27)).padding(.horizontal, 10)
            VStack(spacing: 2) {
                composer
                ChatModels(compact: false)
            }
            HStack(spacing: 14) {
                Button { desk.chooseImport() } label: { Label("Import", systemImage: "square.and.arrow.down") }
                Button("Find literature") { desk.visit(.discover) }
                Button("Add worked example") { desk.addExample() }
                    .help("Add a reading, a proof and a computation about multiplying cosets")
            }.buttonStyle(.link).padding(.horizontal, 10)
        }.onAppear { DispatchQueue.main.async { typing = true } }
    }

    private var wide: Bool { expanded && !starting && available.width >= 740 }

    private var chatMenu: some View {
        HStack(spacing: 5) {
            Menu {
                Button("New chat") { desk.newChat(expanded: expanded) }
                if !turns.isEmpty {
                    Menu("Jump to question") {
                        ForEach(Array(turns.enumerated()), id: \.element.id) { index, turn in
                            Button("\(index + 1). " + turn.question.clipped(70)) { read(from: turn.id) }
                        }
                    }
                }
                Divider()
                ForEach(desk.state.records(.conversation, goal: desk.goal)) { chat in
                    Button(chat.title) { desk.chooseChat(chat, expanded: expanded) }
                }
            } label: {
                Label(expanded ? "Chats" : desk.chat?.title ?? "New chat", systemImage: "bubble.left").lineLimit(1)
            }.menuStyle(.borderlessButton)
            Spacer()
            if !turns.isEmpty {
                Glyph(follow ? "Pause follow" : "Follow latest", follow ? "pause.circle" : "arrow.down.circle") {
                    follow.toggle()
                    if follow {
                        if let id = desk.activeChat { desk.chatPositions[id] = ChatPosition() }
                    } else { desk.transcript?.pause() }
                }
            }
            studyMenu
            if !expanded, let id = desk.activeChat { Glyph("Expand chat", "arrow.up.left.and.arrow.down.right") { desk.visit(.item(id)) } }
            Glyph("New chat", "square.and.pencil") { desk.newChat(expanded: expanded) }
        }.padding(.horizontal, 12).padding(.vertical, 5)
    }

    private var discussion: some View {
        let header = wide ? AnyLayout(HStackLayout(spacing: 4)) : AnyLayout(VStackLayout(spacing: 0))
        return VStack(spacing: 0) {
            header {
                chatMenu.fixedSize(horizontal: wide, vertical: true)
                ChatModels(compact: !wide).overlay {
                    if let ref = desk.highlight, ref.record == desk.activeChat {
                        SelectionTools(ref: ref).frame(maxHeight: .infinity).background(Color.chalk)
                    }
                }
            }.padding(.top, wide ? 5 : 0)
            if let origin = desk.chat?.record.content.conversation?.origin, origin != desk.attachment {
                HStack {
                    Image(systemName: "arrow.triangle.branch")
                    ReferenceButton(ref: origin)
                    Spacer()
                    if desk.attachment == nil {
                        Glyph("Use passage", "paperclip") { desk.askAbout(origin) }
                    }
                }.font(.callout).padding(.horizontal, 14).padding(.bottom, 5)
            }
            Divider()
            messages
            if let ref = desk.openMaterial {
                HStack(spacing: 5) {
                    Image(systemName: "viewfinder")
                    Text("Using " + desk.state.caption(ref)).font(.caption).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Glyph("Exclude document", "xmark") { desk.excludedContext.insert(ref.record) }
                }.padding(.horizontal, 12).padding(.vertical, 2).foregroundStyle(Color.jade).background(Color.chalk)
            }
            if !desk.extraContext.isEmpty || desk.attachment != nil {
                ViewThatFits(in: .vertical) {
                    attached.fixedSize(horizontal: false, vertical: true)
                    ScrollView { attached }
                }.frame(maxHeight: min(235, desk.viewport.height * 0.25))
                    .fixedSize(horizontal: false, vertical: true)
            }
            composer
        }.background(expanded ? Color.parchment : Color(nsColor: .textBackgroundColor).opacity(0.65))
    }

    private var studyMenu: some View {
        let chat = desk.chat?.record.content.conversation
        let record = desk.state.studyRecord(goal: desk.goal, chat: chat)
        return Menu {
            if let record {
                Button("Open “\(record.title)”") { desk.visit(.item(record.id)) }
                Divider()
            }
            Button("Collect chats, annotations and runs…") { desk.panel = .gather(desk.activeChat) }
            Section("Save guided sessions to") {
                Button("Goal default") { desk.chooseStudy(nil) }
                Button("A separate record for this chat") { desk.chooseStudy(nil, separate: true) }
                ForEach(desk.state.studyRecords(in: desk.goal)) { entry in
                    Button { desk.chooseStudy(entry.id) } label: {
                        if entry.id == record?.id { Label(entry.title, systemImage: "checkmark") }
                        else { Text(entry.title) }
                    }
                }
            }.disabled(running)
        } label: {
            MenuGlyph("Study record", "note.text")
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Study record").accessibilityLabel("Study record")
            .accessibilityValue(record?.title ?? (chat?.separateStudy == true ? "Separate draft" : "Goal default"))
    }

    private func response(_ turn: Turn) -> some View {
        TurnView(turn: turn, current: turn.id == turns.last?.id && running,
                 delta: turn.id == turns.last?.id ? stream : "", activity: activity)
            .id(turn.id)
    }

    private func read(from turn: UUID) {
        guard let chat = desk.activeChat, let offset = turns.firstIndex(where: { $0.id == turn }) else { return }
        preload = max(preload, turns.count - offset)
        follow = false
        desk.chatPositions[chat] = ChatPosition(turn: turn)
        if let transcript = desk.transcript, transcript.owner.chat == chat { transcript.revealTurn() }
    }

    private var messages: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 19) {
                    if turns.isEmpty && !running {
                        introduction
                    }
                    if turns.count > preload {
                        Button("Load earlier messages") { preload += 14 }.buttonStyle(.link)
                    }
                    if turns.count > 2 {
                        LazyVStack(alignment: .leading, spacing: 19) {
                            ForEach(turns.suffix(preload).dropLast(2)) { response($0) }
                        }
                    }
                    ForEach(turns.suffix(2)) { response($0) }
                    if running && turns.last?.status != .started {
                        HStack { ProgressView().controlSize(.small); Text(activity).foregroundStyle(.secondary) }
                    }
                    Color.clear.frame(height: 1).id("tail")
                }.padding(15).frame(maxWidth: 830, alignment: .leading).frame(maxWidth: .infinity)
                    .background {
                        if let id = desk.activeChat {
                            ChatScroll(desk: desk, chat: id, follow: $follow) {
                                reader.scrollTo($0, anchor: .top)
                            }.id(id)
                        }
                    }
            }
            .onChange(of: desk.activeChat, initial: true) { _, _ in
                preload = 12
                guard let id = desk.activeChat else { follow = true; return }
                let last = !running && turns.last?.status == .finished ? turns.last?.id : nil
                let position = ChatPosition.opening(desk.chatPositions[id], latest: last)
                if let turn = position.turn { read(from: turn) }
                else { follow = position.following }
            }
            .onChange(of: desk.location.anchor, initial: true) { _, anchor in
                guard let anchor, anchor.record == desk.activeChat, let turn = anchor.block else { return }
                read(from: turn)
            }
            .onChange(of: turns.last?.id) { _, _ in if follow { reader.scrollTo("tail", anchor: .bottom) } }
            .onChange(of: stream.count) { _, _ in if follow { reader.scrollTo("tail", anchor: .bottom) } }
            .onChange(of: follow) { _, value in if value { reader.scrollTo("tail", anchor: .bottom) } }
        }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 13) {
            Brand(size: 33).padding(.top, 25)
            Text(desk.openMaterial == nil ? "Ask a question" : "Read together").serif(22)
            if let goal = desk.goal {
                Button(desk.state.name(goal)) { desk.visit(.item(goal)) }.buttonStyle(.link).lineLimit(2)
            }
            if desk.access == .scoped && desk.attachment == nil {
                Text("Attach a passage or document to read it in this chat.").foregroundStyle(.secondary)
            }
            if desk.composer.isEmpty {
                Divider()
                if desk.openMaterial?.page != nil {
                    draft("Study in order", "Make an editable plan from the sections of this text. Teach me in order, starting at the first definition. Cite each passage.")
                    draft("Explain this page", "Explain this page from its definitions. Use a small example and show why each step matters.")
                } else {
                    draft("Explain the point of this step")
                    draft("Show me with numbers")
                }
                draft("Check my attempt", "Check my attempt and tell me where I first need another assumption. Leave the solution to me. ")
            }
        }.padding(5)
    }

    private func draft(_ label: String, _ request: String? = nil) -> some View {
        Button {
            desk.composer = request ?? label + ". "
            typing = true
        } label: {
            Label(label, systemImage: "arrow.up.left").font(.callout).multilineTextAlignment(.leading)
        }.buttonStyle(.plain).foregroundStyle(Color.jade)
    }

    private var attached: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let ref = desk.attachment {
                HStack {
                    ReferenceButton(ref: ref)
                    Spacer()
                    Glyph("Detach", "xmark") { desk.attachment = nil }
                }
                if desk.state.current[ref.record]?.kind == .conversation {
                    Label("One earlier exchange · new task", systemImage: "arrow.triangle.branch").font(.caption)
                }
                if ref.region?.snapshot != nil { Label("Selected image included", systemImage: "photo").font(.caption) }
                if !ref.quote.isEmpty { Text(ref.quote).lineLimit(3).font(.caption).foregroundStyle(.secondary) }
                if original { Toggle(desk.replyingTo == nil ? "Keep the answer on this passage" : "Update this annotation with the reply", isOn: $annotate).font(.caption) }
            }
            ForEach(desk.visibleReadings, id: \.self) { link in
                HStack {
                    Image(systemName: "book.closed")
                    ReferenceButton(ref: link)
                    Spacer()
                    Glyph("Detach companion", "xmark") { desk.readAlong.removeAll { $0 == link } }
                }
            }
            ForEach(desk.extraContext.sorted(by: { $0.uuidString < $1.uuidString }), id: \.self) { id in
                HStack {
                    Text(desk.state.name(id)).font(.caption).lineLimit(1)
                    Spacer()
                    Glyph("Detach", "xmark") { desk.extraContext.remove(id) }
                }
            }
        }.padding(.horizontal, 12).padding(.vertical, 7).frame(maxWidth: .infinity, alignment: .leading).background(Color.chalk)
    }

    private func send() {
        guard !running, desk.composer.nonempty != nil else { return }
        desk.send(annotate: original && annotate)
        if let id = desk.activeChat { desk.chatPositions[id] = ChatPosition() }
        follow = true
        typing = true
    }

    private var permissions: some View {
        HStack {
            Menu {
                Picker("Permission for next task", selection: $desk.access) {
                    ForEach(AgentOptions.Access.allCases, id: \.self) { Text($0.rawValue) }
                }
                Divider()
                Toggle("Search public literature", isOn: $desk.literature)
            } label: {
                Label(desk.access.rawValue, systemImage: desk.access == .full ? "lock.open" : "lock")
                    .foregroundStyle(desk.access == .full ? Color.rust : Color.secondary)
            }.fixedSize().menuStyle(.borderlessButton)
            if !wide { Spacer() }
            Button(AgentOptions.load().route == .codexChatGPT ? "Codex" : "API · paid") { desk.visit(.settings) }.buttonStyle(.link)
            Button("Context") { desk.panel = .context }.buttonStyle(.link)
        }.font(.caption)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: starting ? 8 : 4) {
            ComposerInput(focus: $typing, fontSize: chatSize, running: running, send: send)
            HStack(spacing: 5) {
                Menu {
                    ForEach(TutorMode.allCases, id: \.self) { mode in
                        Button(mode.rawValue) { desk.mode = mode }
                    }
                } label: {
                    Text(desk.mode.rawValue).font(.system(size: 12, weight: .medium))
                }.fixedSize().menuStyle(.borderlessButton).help(desk.mode.instructions)
                DictationButton(draft: $desk.composer) { desk.focusAgent() }
                Glyph("Attachments", "paperclip", active: desk.attachment != nil) { desk.panel = .context }
                if let selected = desk.selected, selected.kind != .conversation, desk.attachment == nil {
                    Glyph("Attach document", "doc.badge.plus") { desk.attachment = selected.ref }
                }
                if wide {
                    Divider().frame(height: 14).padding(.horizontal, 4)
                    permissions
                }
                Spacer(minLength: 1)
                if running {
                    if let clock = desk.activeChat.flatMap({ desk.answering[$0] }) {
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            Text(clock.label).font(.caption).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                        }.help("Elapsed includes waiting for permission. Active excludes it.")
                    }
                    Glyph("Stop", "stop.circle.fill") { desk.jobs.first(where: { $0.record == desk.activeChat })?.cancel() }
                        .accessibilityHint("Stops this response. Changes already saved remain in history.")
                } else {
                    Button(action: send) {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 23)).foregroundStyle(Color.jade)
                    }.buttonStyle(.plain).disabled(desk.composer.trimmed.isEmpty)
                        .accessibilityLabel("Send message").help("Send message")
                }
            }
            if !wide {
                Divider()
                permissions
            }
            if desk.literature {
                Text("This request can send search terms to Crossref or arXiv.").font(.caption).foregroundStyle(Color.secondary)
            }
        }.tableSurface(starting ? 11 : 7).padding(starting ? 9 : 6)
    }
}

private struct TurnView: View {
    @Environment(\.inInspector) private var inInspector
    @AppStorage("learning.directions") private var directions = true
    @AppStorage("agent.font") private var chatSize = TextSize.conversation
    @EnvironmentObject var desk: Desk
    let turn: Turn
    let current: Bool
    let delta: String
    let activity: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Spacer(minLength: 10)
                VStack(alignment: .leading, spacing: 6) {
                    if let sketch = turn.sketch { SketchLink(reference: sketch) }
                    if let passage = turn.passage { ReferenceButton(ref: passage) }
                    if let excerpt = turn.submittedExcerpt {
                        DisclosureGroup(turn.isSavedQuestion ? "Saved passage" : "Passage sent") { MathPaper(excerpt, size: chatSize) }.font(.callout)
                    }
                    ForEach(turn.companions ?? [], id: \.self) { link in ReferenceButton(ref: link) }
                    if turn.question.contains("$") || turn.question.contains("\\(") || turn.question.contains("\\[") {
                        MathPaper(turn.question, size: chatSize)
                    } else {
                        Text(mathLabel: turn.question).font(.system(size: chatSize)).textSelection(.enabled).lineSpacing(3)
                    }
                }.padding(.horizontal, 12).padding(.vertical, 9).background(Theme.control, in: RoundedRectangle(cornerRadius: 11))
            }
            if turn.isSavedQuestion {
                HStack {
                    Label("Saved question", systemImage: "bookmark").foregroundStyle(Theme.secondary)
                    Spacer()
                    Button("Use in composer", systemImage: "arrow.down.left") {
                        desk.prepareQuestion(turn)
                    }.buttonStyle(ActionStyle())
                }
            } else { answer }
        }
    }

    private var answer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Brand(size: 17)
                Text(turn.mode.rawValue).fontWeight(.medium)
                if current { ProgressView().controlSize(.mini) }
                Text(current ? activity : turn.provider).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
            }
            if current {
                if !delta.isEmpty { MathPaper(delta, size: chatSize, lesson: true) }
            } else {
                if !turn.answer.isEmpty {
                    MathPaper(turn.answer, size: chatSize, lesson: true, links: turn.inlineLinks) { _, selection, action in
                        guard let chat = desk.chat, !selection.isEmpty else { desk.highlight = nil; return }
                        desk.selectPassage(chat.reference(block: turn.id, quote: selection), action: action)
                    }
                }
                if turn.status != .finished {
                    Text(detail).font(.callout).foregroundStyle(Color.rust).textSelection(.enabled)
                }
                if let changes = turn.changes {
                    let groups = changes.readingGroups(in: desk.state)
                    changeLinks(groups.visible)
                    if !groups.more.isEmpty {
                        DisclosureGroup("Saved work (\(groups.more.count))") {
                            changeLinks(groups.more)
                        }.font(.callout)
                    }
                }
                if !turn.tools.isEmpty {
                    DisclosureGroup("\(turn.tools.count) tool events") {
                        Text(verbatim: turn.tools.joined(separator: "\n\n")).font(.caption).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }.font(.caption).foregroundStyle(.secondary)
                }
                if directions, let suggestions = turn.nextQuestions, !turn.intersects(desk.excludedContext) {
                    DirectionList(turn: turn, questions: suggestions.directions)
                }
                if let usage = turn.usage {
                    Text(usage.timing).font(.caption).foregroundStyle(.secondary)
                        .help("Elapsed includes time waiting for approval. Active excludes it.")
                }
                HStack(spacing: 1) {
                    Glyph("Copy Markdown", "doc.on.doc") {
                        var copy = ReadingCopy(in: desk.state)
                        let text = copy.answer(turn)
                        copyString(text + copy.endnotes)
                    }
                    Glyph("Inspect request", "list.bullet.rectangle") { desk.inspectTrace(turn) }
                    Glyph("Save note", "note.text.badge.plus") { saveNote() }.disabled(turn.answer.isEmpty)
                    if turn.status == .finished || turn.status == .stale, !turn.answer.isEmpty {
                        Glyph("Branch chat", "arrow.triangle.branch") { desk.continueDiscussion(turn) }
                    }
                    Glyph("Prepare retry", "arrow.clockwise") {
                        desk.composer = turn.question
                        desk.retryOf = turn.id
                        desk.sketch = turn.sketch
                        desk.mode = turn.mode
                        desk.attachment = nil
                        if let ref = turn.passage {
                            if let latest = desk.state.retryReference(ref) {
                                desk.attachment = latest
                                desk.readAlong = (turn.companions ?? []).compactMap(desk.state.retryReference)
                                if let id = turn.annotation?.record, let note = desk.state.current[id],
                                   note.record.content.annotation?.passage == latest, !note.record.archived {
                                    desk.extraContext.insert(id)
                                    desk.replyingTo = note.ref
                                }
                                if latest.revision != ref.revision || desk.readAlong != (turn.companions ?? []) {
                                    desk.tell("Readings changed. Check the current attachments before sending.")
                                }
                            } else {
                                desk.tell("The passage is no longer available in this version. Reselect it before sending.")
                            }
                        }
                    }
                    Spacer()
                    Text(turn.date, style: .time).font(.caption2).foregroundStyle(.secondary).padding(.leading, 6)
                }
                if let receipt = turn.recordedUsage {
                    UsageLine(value: UsageTotals(receipt), scope: receipt.chat ?? desk.activeChat, request: receipt.id)
                }
            }
        }
    }

    private func changeLinks(_ changes: [Turn.Change]) -> some View {
        ForEach(changes, id: \.saved) { change in
            Button { openChange(change) } label: {
                let edited = change.original != nil
                let prefix = change.destination(in: desk.state).action
                Label(prefix + " · " + change.title, systemImage: edited ? "arrow.left.arrow.right" : "arrow.up.right.square")
                    .lineLimit(2).multilineTextAlignment(.leading)
            }.buttonStyle(.link).help(change.reason)
        }
    }

    private var detail: String {
        switch turn.status {
        case .cancelled: return "Stopped by request."
        case .started: return "Interrupted before completion. Prepare a new request to continue."
        case .stale: return "Context changed during this answer. Review the original request before relying on it."
        case .failed: return turn.trace
        case .finished: return ""
        }
    }

    private func openChange(_ change: Turn.Change) {
        desk.attempt {
            try desk.flush()
            if let ref = change.original {
                let store = try desk.store()
                desk.panel = try .change(store.dereference(ref), store.dereference(change.saved), ref)
            } else { desk.openReference(change.destination(in: desk.state).ref, fromInspector: inInspector) }
        }
    }

    private func saveNote() {
        desk.attempt {
            let note = Note(originGoal: desk.goal, blocks: [turn.answerBlock(in: desk.chat)], sources: turn.readings, draft: true)
            try desk.add(Record(title: turn.question.clipped(90), content: .note(note), goals: desk.goal.map { [$0] } ?? []))
        }
    }
}


private struct DirectionList: View {
    @EnvironmentObject private var desk: Desk
    let turn: Turn
    let questions: [String]
    @AppStorage("agent.font") private var chatSize = TextSize.conversation
    @State private var hovered: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Where next?").font(.callout.weight(.semibold)).foregroundStyle(.secondary).padding(.bottom, 7)
            ForEach(questions, id: \.self) { prompt in
                Divider()
                Button { desk.prepareDirection(prompt, from: turn) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: "arrow.up.left").foregroundStyle(Color.jade).font(.caption.weight(.semibold))
                        Text(mathLabel: prompt).font(.system(size: chatSize)).lineSpacing(3)
                            .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 2)
                    }.padding(.vertical, 10).padding(.horizontal, 7)
                        .background(hovered == prompt ? Theme.control : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help("Add to your draft")
                    .onHover { over in hovered = over ? prompt : nil }
            }
        }.padding(.top, 9)
    }
}

struct ContextPanel: View {
    @EnvironmentObject var desk: Desk
    @State private var query = ""
    @State private var inspecting = false
    @State private var preview: ContextManifest?
    @State private var failure: String?
    @State private var automatic = Set<UUID>()
    private var request: ContextRequest { desk.nextContext }
    private struct PreviewKey: Equatable {
        var request: ContextRequest
        var heads: [UUID: String]
        var waiting: [UUID: [String]]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetTop("Context for the next message")
            HStack {
                Badge(desk.state.name(desk.goal))
                if let preview {
                    let pages = preview.passages?.count ?? 0
                    let count = preview.excerpts.count
                    Text("\(count) \(count == 1 ? "record" : "records") · \(pages) \(pages == 1 ? "passage" : "passages") · \(preview.omitted) beyond limit").font(.caption)
                } else if failure == nil { ProgressView().controlSize(.small) }
                Spacer()
                Toggle("Preview text", isOn: $inspecting)
            }
            if let failure { Text(failure).foregroundStyle(Color.rust) }
            if let preview {
                let missing = (preview.citations ?? []).filter { $0.status == "Unavailable" }
                if !missing.isEmpty {
                    Label("\(missing.count) unavailable citations. Their passages are omitted.", systemImage: "icloud.slash")
                        .font(.callout).foregroundStyle(Color.rust)
                }
                if inspecting, let digest = preview.textDigest {
                    Button("Copy context digest") { copyString(digest) }
                        .buttonStyle(.link).font(.caption.monospaced())
                }
            }
            if inspecting {
                ScrollView {
                    Text(verbatim: preview?.text ?? "").font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 375).tableSurface()
            } else {
                records
            }
            if let ref = desk.attachment {
                HStack {
                    Text(desk.state.caption(ref)).font(.callout).lineLimit(2)
                    if ref.region?.snapshot != nil { Badge("Image", .lake) }
                    Spacer()
                    Button("Detach") { desk.attachment = nil }
                }
            }
            Text("Your message, recent chat and these excerpts go to the selected provider. Uncheck a record to omit it from this request. This keeps previous discussion and quotations in other records intact. Inspect the sent request on the reply.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Reset context") { automatic = []; desk.extraContext = []; desk.excludedContext = []; desk.attachment = nil }
                Spacer()
                Button("Done") { desk.panel = nil }.keyboardShortcut(.defaultAction)
            }
        }.sheetSurface(660)
            .task(id: PreviewKey(request: request, heads: desk.state.current.mapValues(\.revision), waiting: desk.state.waiting)) {
                guard let library = desk.library else { return }
                failure = nil
                preview = nil
                do {
                    let manifest = try await request.preview(in: library, state: desk.state)
                    try Task.checkCancellation()
                    preview = manifest
                } catch is CancellationError {} catch {
                    if !Task.isCancelled { preview = nil; failure = error.localizedDescription }
                }
            }
    }

    private var records: some View {
        let companions = Dictionary(grouping: preview?.companions ?? [], by: \.record)
        let reasons = Dictionary(uniqueKeysWithValues: (preview?.excerpts ?? []).map {
            ($0.id, ($0.reasons ?? []).joined(separator: " · "))
        })
        var included = preview?.revisions ?? [:]
        for passage in preview?.passages ?? [] where included[passage.id] == nil {
            included[passage.id] = passage.reference.revision
        }
        return VStack(alignment: .leading) {
            TextField("Filter and attach records", text: $query).field()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    ForEach(desk.state.active.filter { item in
                        item.kind != .proposal && item.kind != .conversation &&
                        (query.isEmpty || item.title.localizedCaseInsensitiveContains(query))
                    }) { item in
                        HStack {
                            Toggle(item.title, isOn: Binding(get: { included[item.id] != nil }, set: { on in
                                if on {
                                    desk.excludedContext.remove(item.id)
                                    if automatic.remove(item.id) == nil && !desk.readAlong.contains(where: { $0.record == item.id }) {
                                        desk.extraContext.insert(item.id)
                                    }
                                } else {
                                    if desk.extraContext.remove(item.id) == nil { automatic.insert(item.id) }
                                    desk.excludedContext.insert(item.id)
                                }
                            })).lineLimit(1).disabled(desk.attachment?.record == item.id || preview == nil)
                            Spacer()
                            if let revision = included[item.id] {
                                if let readings = companions[item.id] {
                                    Badge("Companion")
                                        .help(readings.map { desk.state.caption($0) }.joined(separator: "\n"))
                                } else {
                                    Badge(desk.extraContext.contains(item.id) ? "Attached" : "In context")
                                        .help(reasons[item.id] ?? "Included passage")
                                    if revision != item.revision { Badge("Earlier version", .rust) }
                                }
                            } else if request.excludes(item.id) { Badge("Excluded", .rust) }
                            else if desk.extraContext.contains(item.id) { Badge("Beyond limit", .rust) }
                            Button("Focus") { desk.attachment = item.ref }.buttonStyle(.link)
                        }
                    }
                }
            }.frame(height: 290)
        }
    }
}

struct PermissionCard: View {
    @EnvironmentObject var desk: Desk
    let request: Addition

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(request.code == nil ? "Expand this task?" : "Run code on this Mac?").serif(21)
            Text(request.grant.operation + " · " + request.title).fontWeight(.semibold)
            Text([request.grant.path.nonempty, request.grant.revision.shortDigest].compactMap { $0 }.joined(separator: " · ")).font(.caption.monospaced())
            Text(request.reason).lineLimit(6).textSelection(.enabled)
            if let code = request.code {
                Text("The project can access files and the network with your account permissions. Only run code and dependencies you trust.")
                    .foregroundStyle(Color.rust)
                ScrollView { Text(verbatim: code).font(.system(size: 11, design: .monospaced)).textSelection(.enabled) }
                    .frame(height: 180).frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Button("Skip") { desk.decide(request, allow: false) }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Allow for this task") { desk.decide(request, allow: true) }.buttonStyle(.borderedProminent)
            }
        }.frame(width: 435)
    }
}
