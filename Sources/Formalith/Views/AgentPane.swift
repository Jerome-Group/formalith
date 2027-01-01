import SwiftUI
import Providers

struct AgentPane: View {
    @EnvironmentObject var desk: Desk
    @Environment(\.documentSize) private var available
    var expanded = false
    var starting = false
    @AppStorage("agent.font") private var chatSize = TextSize.conversation
    @State private var annotate = false
    @State private var focusSketch = false
    @State private var preload = 12
    @State private var contents: [DiscussionEntry]?
    @State private var replyFromContents: Reference?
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
            .onChange(of: desk.drawing?.id) { _, _ in focusSketch = false }
            .onChange(of: desk.attachment) { _, updated in
                if replyFromContents != updated { replyFromContents = nil }
                if updated != nil && updated != replyFromContents { typing = true; annotate = desk.replyingTo != nil }
            }
    }

    private var start: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("What would you like to understand?").serif(24)
            Text("Ask a question, paste an exercise or attach a paper. You can build a study plan from the conversation.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            composer
        }.onAppear { DispatchQueue.main.async { typing = true } }
    }

    private var width: CGFloat { expanded ? available.width : desk.display.inspectorWidth }
    private var narrow: Bool { width < 515 }
    private var wide: Bool { width >= 750 }

    private var chatMenu: some View {
        Menu {
            Button("New chat") { desk.newChat(expanded: expanded) }
            if !expanded, let id = desk.activeChat {
                Button("Open full chat") { desk.visit(.item(id)) }
            }
            if !turns.isEmpty {
                Button(follow ? "Pause follow" : "Follow latest") { toggleFollow() }
                Button("Find in chat…", action: showContents)
            }
            if !wide { Menu("Study record") { studyItems } }
            Divider()
            ForEach(desk.state.records(.conversation, goal: desk.goal)) { chat in
                Button {
                    desk.chooseChat(chat, expanded: expanded)
                } label: {
                    if chat.id == desk.activeChat { Label(MathLabel.plain(chat.title), systemImage: "checkmark") }
                    else { Text(mathLabel: chat.title) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "bubble.left")
                if !narrow { Text(mathLabel: expanded ? "Chats" : desk.chat?.record.displayTitle ?? desk.pendingCourseChat?.displayTitle ?? "New chat").lineLimit(1) }
            }
        }.menuStyle(.borderlessButton).fixedSize().help("Chats and study record")
            .accessibilityLabel("Chats").accessibilityValue(desk.chat?.title ?? desk.pendingCourseChat?.title ?? "New chat")
    }

    private func showContents() {
        typing = false
        contents = turns.enumerated().map { DiscussionEntry($0.element, at: $0.offset) }
    }

    private var contentsButton: some View {
        Button(action: showContents) {
            HStack(spacing: 5) {
                Image(systemName: "list.bullet")
                if width >= 850 { Text("Contents · \(turns.count)") }
            }.frame(minHeight: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain).fixedSize()
        .help("Find a question, topic or page in this chat")
        .accessibilityLabel("Chat contents").accessibilityValue("\(turns.count) questions")
        .reviewControl("chat-contents")
    }

    private func toggleFollow() {
        follow.toggle()
        if follow {
            if let id = desk.activeChat { desk.chatPositions[id] = ChatPosition() }
        } else { desk.transcript?.pause() }
    }

    private var discussion: some View {
        let welcome = desk.isWorkspaceChat && turns.isEmpty && expanded && !running &&
            desk.drawing == nil && desk.sketch == nil && desk.attachment == nil && desk.extraContext.isEmpty
        return VStack(spacing: 0) {
            if let ref = desk.highlight, ref.record == desk.activeChat {
                SelectionTools(ref: ref).frame(minHeight: 34).background(Color.chalk)
            }
            if let origin = (desk.chat?.record ?? desk.pendingCourseChat)?.content.conversation?.origin, origin != desk.attachment {
                HStack {
                    Image(systemName: "arrow.triangle.branch")
                    ReferenceButton(ref: origin)
                    Spacer()
                    if desk.attachment == nil {
                        Glyph("Use passage", "paperclip") { desk.askAbout(origin) }
                    }
                }.font(.callout).padding(.horizontal, 14).padding(.bottom, 5)
            }
            if welcome {
                Spacer(minLength: 0)
                ViewThatFits(in: .vertical) {
                    workspaceIntroduction.fixedSize(horizontal: false, vertical: true)
                    ScrollView { workspaceIntroduction }
                }
            } else if desk.drawing == nil || (!turns.isEmpty && !focusSketch) {
                messages
            }
            if let ref = desk.openMaterial {
                HStack(spacing: 5) {
                    Image(systemName: "viewfinder")
                    Text(mathLabel: "Using " + desk.state.caption(ref)).font(.caption).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Glyph("Exclude document", "xmark") { desk.excludedContext.insert(ref.record) }
                }.padding(.horizontal, 12).padding(.vertical, 2).foregroundStyle(Color.jade).background(Color.chalk)
            }
            if !desk.extraContext.isEmpty || (desk.attachment != nil && desk.attachment != replyFromContents) {
                ViewThatFits(in: .vertical) {
                    attached.fixedSize(horizontal: false, vertical: true)
                    ScrollView { attached }
                }.frame(maxHeight: min(235, desk.viewport.height * 0.25))
                    .fixedSize(horizontal: false, vertical: true)
            }
            composer
            if welcome { Spacer(minLength: 0) }
        }.background(expanded ? Color.parchment : Color(nsColor: .textBackgroundColor).opacity(0.65))
        .overlay {
            if let contents {
                ZStack {
                    Color.black.opacity(0.16).contentShape(Rectangle()).onTapGesture { self.contents = nil }
                    ChatContents(entries: contents, jump: { id in
                        self.contents = nil
                        replyFromContents = desk.focusReply(id, replacing: replyFromContents)
                        read(from: id)
                    }, close: { self.contents = nil }).padding(12)
                }
            }
        }
        .onChange(of: desk.activeChat) { _, chat in
            contents = nil
            if replyFromContents?.record != chat { replyFromContents = nil }
        }
        .onChange(of: follow) { _, following in
            if following, let replyFromContents { _ = desk.focusReply(nil, replacing: replyFromContents) }
        }
    }

    private var studyMenu: some View {
        let chat = desk.chat?.record.content.conversation
        let record = desk.state.studyRecord(goal: desk.goal, chat: chat)
        return Menu { studyItems } label: {
            MenuGlyph("Study record", "note.text")
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Study record").accessibilityLabel("Study record")
            .accessibilityValue(record?.title ?? (chat?.separateStudy == true ? "Separate draft" : "Goal default"))
    }

    @ViewBuilder private var studyItems: some View {
        let record = desk.state.studyRecord(goal: desk.goal, chat: desk.chat?.record.content.conversation)
        if let record {
            Button("Open “\(MathLabel.plain(record.title))”") { desk.visit(.item(record.id)) }
            Divider()
        }
        Button("Collect chats, annotations and runs…") { desk.panel = .gather(desk.activeChat) }
        Section("Save guided sessions to") {
            Button("Goal default") { desk.chooseStudy(nil) }
            Button("A separate record for this chat") { desk.chooseStudy(nil, separate: true) }
            ForEach(desk.state.studyRecords(in: desk.goal)) { entry in
                Button { desk.chooseStudy(entry.id) } label: {
                    if entry.id == record?.id { Label(MathLabel.plain(entry.title), systemImage: "checkmark") }
                    else { Text(mathLabel: entry.title) }
                }
            }
        }.disabled(running)
    }

    private func response(_ turn: Turn, discussions: [UUID: [InlineLink]]) -> some View {
        TurnView(turn: turn, current: turn.id == turns.last?.id && running,
                 delta: turn.id == turns.last?.id ? stream : "", activity: activity,
                 discussions: discussions[turn.id] ?? []) { id in
            replyFromContents = desk.focusReply(id, replacing: replyFromContents)
            read(from: id)
        }.id(turn.id)
    }

    private func read(from turn: UUID) {
        guard let chat = desk.activeChat, let offset = turns.firstIndex(where: { $0.id == turn }) else { return }
        preload = max(preload, turns.count - offset)
        follow = false
        desk.chatPositions[chat] = ChatPosition(turn: turn)
        if let transcript = desk.transcript, transcript.owner.chat == chat { transcript.revealTurn() }
    }

    private var messages: some View {
        let discussions = desk.chat?.arithmeticDiscussions ?? [:]
        return ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 19) {
                    if turns.isEmpty && !running {
                        if desk.isWorkspaceChat { workspaceIntroduction }
                        else { introduction }
                    }
                    if turns.count > preload {
                        Button("Load earlier messages") { preload += 14 }.buttonStyle(.link)
                    }
                    if turns.count > 2 {
                        LazyVStack(alignment: .leading, spacing: 19) {
                            ForEach(turns.suffix(preload).dropLast(2)) { response($0, discussions: discussions) }
                        }
                    }
                    ForEach(turns.suffix(2)) { response($0, discussions: discussions) }
                    if !running, let last = turns.last, let range = desk.nextReading(after: last) {
                        Button {
                            desk.attempt { try desk.prepareReading(range, reveal: true) }
                        } label: {
                            Label("Continue with \(range.label)", systemImage: "book.pages")
                        }
                        .buttonStyle(.link)
                        .reviewControl("next-pages")
                        .help("Attach the next pages and prepare a question to edit before sending")
                    }
                    if running && turns.last?.status != .started {
                        HStack { ProgressView().controlSize(.small); Text(activity).foregroundStyle(.secondary) }
                    }
                    Color.clear.frame(height: 1).id("tail")
                }.padding(.horizontal, wide ? 28 : 14).padding(.vertical, 20).frame(maxWidth: 960, alignment: .leading).frame(maxWidth: .infinity)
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
                replyFromContents = desk.focusReply(turn, replacing: replyFromContents)
                read(from: turn)
            }
            .onChange(of: turns.last?.id) { _, _ in if follow { reader.scrollTo("tail", anchor: .bottom) } }
            .onChange(of: stream.count) { _, _ in if follow { reader.scrollTo("tail", anchor: .bottom) } }
            .onChange(of: follow) { _, value in if value { reader.scrollTo("tail", anchor: .bottom) } }
        }
    }

    private var workspaceIntroduction: some View {
        let scoped = desk.effectiveAccess == .scoped
        let items = desk.overview
        return VStack(alignment: .leading, spacing: 15) {
            Text("What would you like to do in \(desk.title)?").serif(26)
                .fixedSize(horizontal: false, vertical: true)
            if scoped {
                Text(desk.hostLimitsAccess
                     ? "Attach a passage to work on. The host Mac limits this chat to the material you choose."
                     : "Attach a passage to work on. Full access lets this chat find and organize work across subjects.")
                    .foregroundStyle(Theme.secondary).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: narrow ? 1 : 2), spacing: 10) {
                    if !items.goals.isEmpty {
                        starter("Find my next step", "arrow.triangle.branch",
                                "Look across my active goals and unfinished exercises. Suggest one concrete next step and explain why. No edits.")
                    }
                    starter("Build a study plan", "checklist",
                            "Create a goal with a short roadmap, a note and a first exercise for ")
                    if items.unfiled.isEmpty {
                        starter("Connect two topics", "link",
                                "Using my notes and sources, show how these two topics connect. Cite the passages you use.\n")
                    } else {
                        starter("Organize unfiled work", "folder.badge.plus",
                                "Find the notes and chats that still need a home. Suggest a subject and goal for each, then wait for me to choose. No edits.")
                    }
                    starter("Adjust reading settings", "textformat.size",
                            "Show me my current reading settings and suggest a more comfortable layout for long proofs. No changes.")
                }
            }
        }.padding(.vertical, 18).frame(maxWidth: 928, alignment: .leading).padding(.horizontal, wide ? 28 : 14)
    }

    private func starter(_ label: String, _ symbol: String, _ prompt: String) -> some View {
        Button {
            desk.composer += (desk.composer.isEmpty ? "" : "\n") + prompt
            typing = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(Theme.accent).frame(width: 20)
                Text(label).multilineTextAlignment(.leading)
                Spacer(minLength: 2)
                Image(systemName: "arrow.up.left").font(.caption).foregroundStyle(Theme.secondary)
            }.padding(.vertical, 9).contentShape(Rectangle())
        }.buttonStyle(ActionStyle()).help(prompt)
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 13) {
            Brand(size: 33).padding(.top, 25)
            Text(mathLabel: desk.pendingCourseChat?.displayTitle ?? (desk.openMaterial == nil ? "Ask a question" : "Read together")).serif(22)
            if let pending = desk.pendingCourseChat {
                Text("Your first message starts this chat. The other questions in this set share it.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .help(pending.title)
            } else if let goal = desk.goal {
                Button(MathLabel.plain(desk.state.name(goal))) { desk.visit(.item(goal)) }.buttonStyle(.link).lineLimit(2)
            }
            if desk.effectiveAccess == .scoped && desk.attachment == nil {
                Text("Attach a passage or document to read it in this chat.").foregroundStyle(.secondary)
            }
            if desk.composer.isEmpty {
                Divider()
                if let item = desk.selected, let exercise = item.record.content.exercise {
                    Button { desk.attempt { try desk.preparePractice(item.id) } } label: {
                        Label("Ask for one hint", systemImage: "lightbulb")
                    }.buttonStyle(.plain).foregroundStyle(Color.jade)
                    if let last = exercise.attempts.last {
                        Button { desk.attempt { try desk.preparePractice(item.id, attempt: last.id) } } label: {
                            Label("Check my last attempt", systemImage: "checkmark.circle")
                        }.buttonStyle(.plain).foregroundStyle(Color.jade)
                    }
                } else if desk.openMaterial?.page != nil {
                    draft("Study in order", "Make an editable plan from the sections of this text. Teach me in order, starting at the first definition. Cite each passage.")
                    draft("Explain this page", "Explain this page from its definitions. Use a small example and show why each step matters.")
                } else {
                    draft("Explain the point of this step")
                    draft("Show me with numbers")
                }
                if desk.selected?.kind != .exercise {
                    draft("Check my attempt", "Check my attempt and tell me where I first need another assumption. Leave the solution to me. ")
                }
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
            let range = desk.attachment.flatMap { ReadingRange(images: [$0] + desk.visibleReadings) }
            if let range, range.pages.count > 1 {
                HStack(alignment: .firstTextBaseline) {
                    PageAttachments(range: range, companions: desk.visibleReadings)
                    Spacer()
                    Glyph("Detach pages", "xmark") { desk.attachment = nil }
                }
                Toggle("Save the reply as an annotation on PDF page \(range.pages.lowerBound)", isOn: $annotate).font(.caption)
            } else if let ref = desk.attachment {
                HStack {
                    ReferenceButton(ref: ref)
                    Spacer()
                    Glyph("Detach", "xmark") { desk.attachment = nil }
                }
                if desk.state.current[ref.record]?.kind == .conversation {
                    if ref.record == desk.activeChat, let index = turns.firstIndex(where: { $0.id == ref.block }) {
                        Label("Replying to question \(index + 1)", systemImage: "arrowshape.turn.up.left").font(.caption)
                    } else {
                        Label("One earlier exchange · new task", systemImage: "arrow.triangle.branch").font(.caption)
                    }
                }
                if ref.region?.snapshot != nil { Label("Selected image included", systemImage: "photo").font(.caption) }
                if let saved = desk.preparedQuestion, saved.passage == ref, let excerpt = saved.submittedExcerpt {
                    DisclosureGroup("Attached passage") { MathPaper(excerpt, size: chatSize) }.font(.callout)
                } else if !ref.quote.isEmpty { Text(mathLabel: String(ref.quote.prefix(700))).lineLimit(3).font(.caption).foregroundStyle(.secondary) }
                if original { Toggle(desk.replyingTo == nil ? "Save the reply as a passage annotation" : "Update this annotation with the reply", isOn: $annotate).font(.caption) }
            }
            ForEach(range == nil ? desk.visibleReadings : [], id: \.self) { link in
                HStack {
                    Image(systemName: "book.closed")
                    ReferenceButton(ref: link)
                    Spacer()
                    Glyph("Detach companion", "xmark") { desk.readAlong.removeAll { $0 == link } }
                }
            }
            ForEach(desk.extraContext.sorted(by: { $0.uuidString < $1.uuidString }), id: \.self) { id in
                HStack {
                    Text(mathLabel: desk.state.name(id)).font(.caption).lineLimit(1)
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
        let restricted = desk.hostLimitsAccess
        let effective = desk.effectiveAccess
        return Menu {
            Picker("Permission for next task", selection: restricted ? .constant(effective) : $desk.access) {
                ForEach(AgentOptions.Access.allCases, id: \.self) { Text($0.rawValue) }
            }
            .disabled(restricted)
            if restricted { Text("The host Mac limits access to attached material.") }
            if desk.connectedSpace == nil {
                Divider()
                Toggle("Search public literature", isOn: $desk.literature)
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: effective == .full ? "lock.open" : "lock")
                    .foregroundStyle(effective == .full ? Theme.warning : Theme.secondary)
                Text(effective == .full && narrow ? "Full" : effective.rawValue)
            }
        }.fixedSize().menuStyle(.borderlessButton).help("Access for this request and public literature search")
            .accessibilityLabel("Access for next request").accessibilityValue(effective.rawValue)
    }

    private var statusBar: some View {
        let route = AgentOptions.load().route == .codexChatGPT ? "Codex" : "API · paid"
        return HStack(spacing: narrow ? 6 : 11) {
            if !starting {
                chatMenu
                if turns.count > 1 { contentsButton }
                if wide {
                    Glyph("New chat", "square.and.pencil") { desk.newChat(expanded: expanded) }
                    studyMenu
                }
                if !turns.isEmpty && (wide || !follow) {
                    Button(action: toggleFollow) {
                        HStack(spacing: 4) {
                            Image(systemName: follow ? "pause.circle" : "arrow.down.circle")
                            if !follow && width >= 550 { Text("Latest") }
                        }.frame(minWidth: 20, minHeight: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).fixedSize()
                    .help(follow ? "Pause follow" : "Jump to the latest reply and next questions")
                    .accessibilityLabel(follow ? "Pause follow" : "Follow latest")
                    .reviewControl(follow ? "pause-chat" : "follow-chat")
                }
                Divider().frame(height: 12)
            }
            permissions
            Spacer(minLength: 1)
            if desk.connectedSpace != nil {
                Button(desk.link.connected ? "Host Mac" : "Offline") { desk.panel = .nearby }.buttonStyle(.plain).fixedSize().help(desk.link.status)
            } else {
                Button(route) { desk.visit(.settings) }.buttonStyle(.plain).fixedSize().help("Model account settings")
            }
            Button { desk.panel = .context } label: {
                HStack(spacing: 5) {
                    Image(systemName: "square.stack")
                    if width >= 400 { Text("Context") }
                }.frame(minHeight: 24).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Review context").accessibilityLabel("Review context")
            if wide, let id = desk.activeChat, let totals = desk.usage?.group(id)?.totals {
                Button("Chat · " + totals.tokenLabel) { desk.panel = .usage(id) }
                    .buttonStyle(.plain).fixedSize().help(totals.summary)
            }
            Glyph("Usage", "chart.bar") { desk.panel = .usage(desk.activeChat) }
        }
        .font(.callout).tint(Theme.secondary).foregroundStyle(Theme.secondary)
        .padding(.horizontal, 4).frame(minHeight: 27)
    }

    private var composer: some View {
        VStack(spacing: 3) {
            VStack(alignment: .leading, spacing: 10) {
                if let ref = replyFromContents, ref == desk.attachment,
                   let i = turns.firstIndex(where: { $0.id == ref.block }) {
                    HStack(spacing: 8) {
                        Button { read(from: turns[i].id) } label: {
                            Label {
                                Text(mathLabel: "Replying to \(i + 1) · " + DiscussionEntry(turns[i], at: i).title)
                                    .lineLimit(2).multilineTextAlignment(.leading)
                            } icon: { Image(systemName: "arrowshape.turn.up.left") }
                        }.buttonStyle(.plain).foregroundStyle(Theme.accent)
                        Spacer()
                        Glyph("Stop replying to this question", "xmark") { desk.attachment = nil }
                    }.padding(.horizontal, 8).background(Theme.mist, in: RoundedRectangle(cornerRadius: 9))
                }
                if desk.isWorkspaceChat { WorkspaceContextBar() }
                if let current = desk.drawing {
                    let draft = Binding(
                        get: { desk.drawing.flatMap { $0.id == current.id ? $0 : nil } ?? current },
                        set: { if desk.drawing?.id == current.id { desk.drawing = $0 } }
                    )
                    let fillsPane = turns.isEmpty || focusSketch
                    SketchPad(draft: draft, saveLabel: "Attach", cancel: { desk.drawing = nil }, save: desk.attachDrawing)
                        .id(current.id)
                        .frame(minHeight: 195, maxHeight: fillsPane ? .infinity : max(215, desk.viewport.height * 0.48))
                        .layoutPriority(1)
                } else if let sketch = desk.sketch {
                    AttachedSketch(reference: sketch)
                }
                ComposerInput(focus: $typing, fontSize: chatSize, running: running, send: send)
                if narrow {
                    HStack(spacing: 6) {
                        modeMenu
                        Spacer(minLength: 2)
                        ChatModels(compact: true)
                    }.foregroundStyle(Theme.ink)
                }
                composerRow
            }
            .padding(.horizontal, wide ? 14 : 9).padding(.top, wide ? 14 : 9).padding(.bottom, 8)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous)
                .strokeBorder(Theme.secondary.opacity(0.32), lineWidth: 0.9))
            .shadow(color: Color.black.opacity(0.06), radius: 8, y: 3)
            statusBar
            if desk.literature {
                Text("This request can send search terms to Crossref or arXiv.")
                    .font(.caption).foregroundStyle(Theme.secondary)
            }
        }
        .frame(maxWidth: 980).padding(.horizontal, wide ? 24 : 10).padding(.vertical, wide ? 11 : 7)
    }

    private var modeMenu: some View {
        Menu {
            ForEach(TutorMode.allCases, id: \.self) { mode in
                Button { desk.mode = mode } label: {
                    if desk.mode == mode { Label(mode.rawValue, systemImage: "checkmark") }
                    else { Text(mode.rawValue) }
                }
            }
        } label: {
            Text(desk.mode.rawValue).fontWeight(.medium).lineLimit(1)
        }.fixedSize().menuStyle(.borderlessButton).help(desk.mode.instructions)
            .accessibilityLabel("Mode").accessibilityValue(desk.mode.rawValue)
    }

    private var composerRow: some View {
        HStack(spacing: narrow ? 3 : 7) {
            Glyph("Attach a passage or document", "plus.circle", active: desk.attachment != nil) { desk.panel = .context }
            if !narrow, let selected = desk.selected, selected.kind != .conversation, desk.attachment == nil {
                Glyph("Attach current document", "doc.badge.plus") { desk.attachment = selected.ref }
            }
            Glyph("Sketch", "pencil.tip", active: desk.drawing != nil || desk.sketch != nil) {
                desk.beginDrawing()
            }.disabled(desk.drawing != nil)
            if desk.drawing != nil && !turns.isEmpty {
                Glyph(focusSketch ? "Show discussion" : "Expand drawing", focusSketch ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                    focusSketch.toggle()
                }
            }
            if !narrow { modeMenu }
            Spacer(minLength: 0)
            if !narrow { ChatModels(compact: !wide).layoutPriority(1) }
            if running {
                if !narrow, let clock = desk.activeChat.flatMap({ desk.answering[$0] }) {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(clock.label).font(.caption).monospacedDigit().lineLimit(1)
                    }.help("Elapsed time includes waiting for approval. Active time excludes it.")
                }
                Glyph("Stop", "stop.circle.fill") { desk.jobs.first(where: { $0.record == desk.activeChat })?.cancel() }
                    .accessibilityHint("Stops this response. Changes already saved remain in history.")
            } else {
                if !narrow { Divider().frame(height: 16) }
                DictationButton(draft: $desk.composer) { desk.focusAgent() }
                    .id(desk.composerKey)
                let canSend = desk.composer.nonempty != nil && desk.drawing == nil
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(canSend ? Theme.onAccent : Theme.secondary)
                        .frame(width: 28, height: 28)
                        .background(canSend ? Theme.accent : Theme.control, in: Circle()).contentShape(Circle())
                }.buttonStyle(.plain).disabled(!canSend).accessibilityLabel("Send message").help("Send message")
            }
        }.tint(Theme.ink).foregroundStyle(Theme.ink)
    }
}

private struct ChatContents: View {
    let entries: [DiscussionEntry]
    let jump: (UUID) -> Void
    let close: () -> Void
    @State private var filter = ""
    @FocusState private var searching: Bool

    var body: some View {
        let results = entries.filter { $0.matches(filter.trimmed) }
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("In this chat").font(.headline)
                Text("\(entries.count)").monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                Glyph("Close contents", "xmark", action: close).keyboardShortcut(.cancelAction)
            }.padding(.bottom, 10)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Find a topic, question or page", text: $filter)
                    .textFieldStyle(.plain).focused($searching)
                    .onSubmit { if let first = results.first { jump(first.id) } }
                if !filter.isEmpty { Glyph("Clear search", "xmark.circle.fill") { filter = "" } }
            }.padding(9).background(Theme.control, in: RoundedRectangle(cornerRadius: 8))
            .padding(.bottom, 8)
            if results.isEmpty {
                ContentUnavailableView.search(text: filter)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(results) { entry in
                            Button { jump(entry.id) } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    Text("\(entry.number)").font(.callout.monospacedDigit())
                                        .frame(minWidth: 20, alignment: .trailing).foregroundStyle(Color.jade)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(mathLabel: entry.title).fontWeight(.medium).lineLimit(2)
                                        if !entry.caption.isEmpty {
                                            Text(mathLabel: entry.caption).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                        }
                                    }.multilineTextAlignment(.leading)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 10).padding(.horizontal, 6).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .reviewControl("chat-entry-" + entry.id.uuidString)
                            if entry.id != results.last?.id { Divider().padding(.leading, 38) }
                        }
                    }
                }.id(filter)
            }
        }
        .padding(14).frame(maxWidth: 430, maxHeight: 534)
        .background {
            RoundedRectangle(cornerRadius: 16).fill(Theme.card)
                .shadow(color: .black.opacity(0.22), radius: 16, y: 5)
        }
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.secondary.opacity(0.3)))
        .onAppear { searching = true }
        .onExitCommand(perform: close)
    }
}

private struct PageAttachments: View {
    let range: ReadingRange
    let companions: [Reference]

    var body: some View {
        DisclosureGroup {
            ForEach([range.first] + companions, id: \.self) { ref in
                ReferenceButton(ref: ref)
            }
        } label: {
            HStack {
                Label(range.label, systemImage: "photo.stack").fixedSize().foregroundStyle(Color.jade)
                if let title = range.first.sourceTitle {
                    Text(mathLabel: title).lineLimit(1).foregroundStyle(.secondary)
                }
            }
        }.font(.callout)
    }
}

private struct TurnView: View {
    @Environment(\.inInspector) private var inInspector
    @AppStorage("agent.font") private var chatSize = TextSize.conversation
    @AppStorage("learning.directions") private var directions = true
    @EnvironmentObject var desk: Desk
    let turn: Turn
    let current: Bool
    let delta: String
    let activity: String
    let discussions: [InlineLink]
    let jump: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Spacer(minLength: 10)
                VStack(alignment: .leading, spacing: 6) {
                    if let sketch = turn.sketch { SketchLink(reference: sketch) }
                    if let range = ReadingRange(images: turn.readings), range.pages.count > 1 {
                        PageAttachments(range: range, companions: turn.companions ?? [])
                    } else {
                        if let passage = turn.passage { ReferenceButton(ref: passage) }
                        ForEach(turn.companions ?? [], id: \.self) { link in ReferenceButton(ref: link) }
                    }
                    if let excerpt = turn.submittedExcerpt {
                        DisclosureGroup(turn.isSavedQuestion ? "Saved passage" : "Passage sent") { MathPaper(excerpt, size: chatSize) }.font(.callout)
                    }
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
                ForEach(discussions, id: \.self) { link in
                    if let id = link.resolved?.block {
                        Button { jump(id) } label: {
                            Label(link.label, systemImage: "arrow.turn.down.right")
                        }.buttonStyle(.link).reviewControl("discussion-" + id.uuidString)
                    }
                }
                if !turn.answer.isEmpty {
                    MathPaper(turn.reviewedAnswer, size: chatSize, lesson: true, links: turn.inlineLinks) { _, selection, action in
                        guard let chat = desk.chat, !selection.isEmpty else { desk.highlight = nil; return }
                        desk.selectPassage(chat.reference(block: turn.id, quote: selection), action: action)
                    }
                }
                if turn.status != .finished {
                    Text(detail).font(.callout).foregroundStyle(Color.rust).textSelection(.enabled)
                    if turn.status != .stale {
                        Button("Prepare retry", systemImage: "arrow.clockwise") { desk.attempt { try desk.prepareRetry(turn) } }
                            .buttonStyle(ActionStyle()).reviewControl("prepare-retry-" + turn.id.uuidString)
                    }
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
                HStack(spacing: 1) {
                    Glyph("Copy Markdown", "doc.on.doc") {
                        var copy = ReadingCopy(in: desk.state)
                        let text = copy.answer(turn)
                        copyString(text + copy.endnotes)
                    }.disabled(turn.answer.isEmpty)
                    Glyph("Inspect request", "list.bullet.rectangle") { desk.inspectTrace(turn) }
                    Glyph("Save note", "note.text.badge.plus") { saveNote() }.disabled(turn.answer.isEmpty)
                    if turn.status == .finished || turn.status == .stale, !turn.answer.isEmpty {
                        Glyph("Branch chat", "arrow.triangle.branch") { desk.continueDiscussion(turn) }
                    }
                    if turn.status == .finished || turn.status == .stale {
                        Glyph("Prepare retry", "arrow.clockwise") { desk.attempt { try desk.prepareRetry(turn) } }
                    }
                    Spacer()
                    if let receipt = turn.recordedUsage {
                        let totals = turn.responseTotals
                        let detail = [totals.receipt, totals.splitLabel, turn.usage?.timing, turn.suggestionUsage.map { "Next questions · " + $0.timing }].compactMap { $0 }.joined(separator: " · ")
                        Button { desk.panel = .usage(receipt.chat ?? desk.activeChat, request: receipt.id) } label: {
                            ViewThatFits {
                                Text(receipt.samples.isEmpty && turn.reportedTokens == nil ? "Usage unknown" : totals.tokenLabel).fixedSize()
                                Image(systemName: "chart.bar")
                            }
                        }
                        .buttonStyle(.plain).font(.caption.monospacedDigit())
                        .help(detail).accessibilityLabel("Usage · " + detail)
                    }
                    Text(turn.date, style: .time).font(.caption).fixedSize().padding(.leading, 10)
                        .help(turn.usage?.timing ?? turn.date.formatted())
                }.foregroundStyle(Theme.secondary)
                if directions, let suggestions = turn.nextQuestions, !turn.intersects(desk.excludedContext) {
                    DirectionList(turn: turn, questions: suggestions.directions)
                }
            }
        }
    }

    private func changeLinks(_ changes: [Turn.Change]) -> some View {
        ForEach(changes, id: \.saved) { change in
            Button { openChange(change) } label: {
                let edited = change.original != nil
                let prefix = change.destination(in: desk.state).action
                Label(prefix + " · " + MathLabel.plain(change.title), systemImage: edited ? "arrow.left.arrow.right" : "arrow.up.right.square")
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
            ForEach(Array(questions.enumerated()), id: \.element) { index, prompt in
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
                    .reviewControl("direction-\(index + 1)")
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
                if let inventory = preview.inventory {
                    Text(verbatim: String(inventory.prefix(while: { !$0.isNewline }))).font(.caption).foregroundStyle(.secondary)
                }
                if let linked = preview.linkedWorkspaces {
                    Text("Linked outlines · " + linked.map(\.name).joined(separator: ", ")).font(.caption).foregroundStyle(Color.jade)
                }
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
                    Text(mathLabel: desk.state.caption(ref)).font(.callout).lineLimit(2)
                    if ref.region?.snapshot != nil { Badge("Image", .lake) }
                    Spacer()
                    Button("Detach") { desk.attachment = nil }
                }
            }
            Text(request.chore == nil
                 ? "Your message, recent chat and these excerpts go to the selected provider. Uncheck a record to omit it from this request. Other records may still quote it. Inspect the sent request on the reply."
                 : "This request uses your message and the listed details. Earlier conversation and unrelated excerpts stay out. Inspect the sent request on the reply.")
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
    private var setting: Bool { request.grant.operation == "Change app setting" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(setting ? "Change this Mac’s settings?" : request.code == nil ? "Expand this task?" : "Run code on this Mac?").serif(21)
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
                Button(setting ? "Apply change" : "Allow for this task") { desk.decide(request, allow: true) }.buttonStyle(.borderedProminent)
            }
        }.frame(width: 435)
    }
}
