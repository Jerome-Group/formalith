import SwiftUI
import WebKit

struct StudyArticle: Equatable, Encodable {
    let heading: String?
    let subtitle: String?
    let record: UUID
    let revision: String
    let lastQuestion: UUID?

    var placeKey: String {
        let key = "studyPlace." + record.uuidString
        #if DEBUG && targetEnvironment(simulator)
        if let run = ProcessInfo.processInfo.environment["FORMALITH_TEST_RUN"].flatMap(UUID.init(uuidString:)) {
            return run.uuidString + "." + key
        }
        #endif
        return key
    }
}

@MainActor @Observable
final class ReadingOutline {
    struct Item: Identifiable, Equatable {
        let id: String
        let title: String
        let caption: String?
        let nested: Bool
    }

    var items: [Item] = []
    var active = ""
    @ObservationIgnored weak var web: WKWebView?

    func receive(_ body: Any, article: StudyArticle) {
        if let values = body as? [[String: String]] {
            items = values.compactMap { entry in
                guard let id = entry["id"], let title = entry["title"] else { return nil }
                return Item(id: id, title: title, caption: entry["caption"], nested: entry["nested"] == "yes")
            }
        } else if let place = body as? [String: Any], let id = place["id"] as? String,
                  let fraction = place["fraction"] as? Double, (0...1).contains(fraction),
                  items.contains(where: { $0.id == id }) {
            if active != id { active = id }
            UserDefaults.standard.set(["revision": article.revision, "id": id, "fraction": fraction], forKey: article.placeKey)
        }
    }

    func rows(_ entries: [String: DiscussionEntry], matching query: String) -> [Item] {
        let filter = query.trimmed
        let group = items.prefix { $0.id != active }.last { !$0.nested }?.id
        let current = items.first { $0.id == active }?.nested == true ? group : active
        let focused = !entries.isEmpty && items.count > 20
        var parent: String?
        return items.compactMap { item in
            if !item.nested { parent = item.id }
            if let entry = entries[item.id] {
                guard entry.matches(filter) else { return nil }
                let caption = [item.caption, entry.caption.nonempty].compactMap { $0 }.joined(separator: " · ")
                return Item(id: item.id, title: entry.title, caption: caption.nonempty, nested: false)
            }
            if !filter.isEmpty {
                return item.title.localizedStandardContains(filter) || item.caption?.localizedStandardContains(filter) == true ? item : nil
            }
            return focused && item.nested && parent != current ? nil : item
        }
    }

    func excerpt() async -> String {
        let text = try? await web?.callAsyncJavaScript("return visibleExcerpt()", contentWorld: .page)
        return text as? String ?? ""
    }

    func jump(_ item: Item) {
        active = item.id
        web?.callAsyncJavaScript("goToSection(id, 0)", arguments: ["id": item.id], in: nil, in: .page, completionHandler: nil)
    }
}

struct StudyReader: View {
    @Environment(MobileWorkspace.self) private var workspace
    @Environment(ReadingPath.self) private var path
    @AppStorage("learning.directions") private var directions = true
    let outline: ReadingOutline
    @State private var showSheet = false
    @State private var showSide = true
    #if DEBUG
    @State private var openedExample = false
    #endif
    @Environment(\.horizontalSizeClass) private var width
    let saved: Saved
    let anchor: Reference?
    let isHistory: Bool
    let open: (InlineLink) -> Void
    let select: (MathSelection?) -> Void

    private var article: StudyArticle {
        let title: String? = saved.kind == .conversation ? nil : saved.title
        let version = isHistory ? "Saved version · " + saved.date.formatted(date: .abbreviated, time: .shortened) : nil
        let chat = saved.record.content.conversation
        let course = chat?.origin.flatMap { workspace.overview.courses[$0.record] }
        let last = !isHistory && course != nil ? chat?.turns.last?.id : nil
        return StudyArticle(heading: title, subtitle: version, record: saved.id, revision: saved.revision, lastQuestion: last)
    }

    private var parts: [MathPart] {
        switch saved.record.content {
        case .note(let note):
            let blocks = note.blocks.filter { $0.text.nonempty != nil || $0.id == anchor?.block }
            if blocks.isEmpty { return [MathPart("This note is empty. Use Edit to add a section.")] }
            var parts = blocks.map { MathPart($0).linking($0.inlineLinks, in: workspace.state) }
            var linked = Set(parts.flatMap(\.links).compactMap(\.target.resolved))
            for (index, block) in blocks.enumerated() {
                let sources = block.citations + (index == blocks.count - 1 ? note.sources : [])
                parts[index].appendReadings(sources.filter { linked.insert($0).inserted }, in: workspace.state)
            }
            return parts
        case .conversation(let chat):
            if chat.turns.isEmpty { return [MathPart("Choose Reply in chat to start asking questions.")] }
            let totals = isHistory ? nil : workspace.usage?.group(saved.id)?.totals
            let discussions = isHistory ? [:] : saved.arithmeticDiscussions
            return chat.turns.enumerated().map { index, turn in
                var part = MathPart(turn.reviewedAnswer, label: "Question \(index + 1)", id: turn.id)
                part.question = turn.question
                part.submittedExcerpt = turn.submittedExcerpt
                if directions && !isHistory { part.directions = turn.nextQuestions?.directions }
                if turn.recordedUsage != nil {
                    let value = turn.responseTotals
                    part.usage = value.receipt + " · " + value.splitLabel
                }
                if index == chat.turns.count - 1, let totals, totals.requests > 1 || part.usage == nil {
                    part.total = "Chat · " + totals.summary + " · " + totals.splitLabel
                }
                part.stamp = turn.mode.rawValue + " · " + turn.date.formatted(date: .abbreviated, time: .shortened)
                if turn.status != .finished || turn.answer.nonempty == nil {
                    part.status = turn.isSavedQuestion ? "Saved question" : turn.status.rawValue.capitalized
                }
                part = part.linking(turn.inlineLinks, changes: turn.changes, in: workspace.state)
                part.appendReadings(turn.readings, in: workspace.state)
                if let links = discussions[turn.id] {
                    part.discussions = links.compactMap { link in
                        link.resolved?.block.map { .init(id: $0, label: link.label) }
                    }
                }
                if let sketch = turn.sketch {
                    let label = "Handwritten work"
                    part.outcomes.insert(ReadingCitation(InlineLink(text: label, label: label, targets: [sketch]), in: workspace.state), at: 0)
                }
                return part
            }
        default: return []
        }
    }

    var body: some View {
        GeometryReader { frame in
            let wide = frame.size.width >= 1080
            HStack(spacing: 0) {
                if wide && showSide && outline.items.count > 1 {
                    sections(showTitle: true)
                        .frame(width: min(324, frame.size.width * 0.25))
                        .background(Theme.paper)
                    Divider()
                }
                MathText(parts: parts, anchor: anchor?.block, article: article, outline: outline,
                         open: open, select: select, followUp: { id, prompt in
                    guard let turn = saved.record.content.conversation?.turns.first(where: { $0.id == id }),
                          turn.nextQuestions?.directions.contains(prompt) == true else { return }
                    if !isHistory, workspace.services?.model != nil {
                        let lead = turn.replyLead(in: saved.record.content.conversation?.turns ?? [])
                        path.newConversation = RecordDraft(record: saved.record, base: saved.revision, prefill: lead + prompt)
                    } else {
                        path.excerpt = ReadingExcerpt(saved, text: turn.reviewedAnswer, origin: saved.reference(block: id), prompt: prompt)
                    }
                }).background(Theme.card)
            }
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if outline.items.count > 1 {
                        Button("Contents", systemImage: "list.bullet") {
                            if wide { showSide.toggle() } else { showSheet = true }
                        }
                    }
                    if width != .compact {
                        Menu { ReadingSizeControls() } label: {
                            Label("Reading options", systemImage: "textformat.size")
                        }
                    }
                    NavigationLink(value: Destination.related(saved)) {
                        Label("Sources and connections", systemImage: "link")
                    }
                }
            }
        }
        #if DEBUG
        .task {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("--formalith-demo"), args.contains("--formalith-beside"), !openedExample, path.pages.count == 1,
               saved.record.content.conversation?.turns.first?.passage != nil {
                openedExample = true
                for _ in 0..<60 {
                    guard !Task.isCancelled else { return }
                    if let web = outline.web {
                        let clicked = try? await web.callAsyncJavaScript("""
                        const button = document.querySelector('nav.outcomes > button');
                        if (!button) return false;
                        button.click();
                        return true;
                        """, contentWorld: .page)
                        if clicked as? Bool == true { return }
                    }
                    try? await Task.sleep(for: .milliseconds(70))
                }
                workspace.alert = "The example citation did not appear."
            }
        }
        #endif
        .sheet(isPresented: $showSheet) {
            NavigationStack {
                sections(showTitle: false)
                    .background(Theme.paper)
                    .navigationTitle("Contents")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSheet = false } } }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func sections(showTitle: Bool) -> some View {
        ReaderContents(outline: outline, saved: saved, showTitle: showTitle) { showSheet = false }
    }
}

private struct ReaderContents: View {
    let outline: ReadingOutline
    let saved: Saved
    let showTitle: Bool
    let close: () -> Void
    @State private var entries = [String: DiscussionEntry]()
    @State private var filter = ""

    var body: some View {
        let rows = outline.rows(entries, matching: filter)
        VStack(alignment: .leading, spacing: 4) {
            if showTitle {
                Text("Contents").font(.system(.title2, design: .serif, weight: .semibold))
                    .padding(.horizontal, 20).padding(.top, 12)
            }
            if outline.items.count > 3 {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondary)
                    TextField(entries.isEmpty ? "Find a section" : "Topic, question or page", text: $filter)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .submitLabel(.go)
                        .onSubmit { if let first = rows.first { select(first) } }
                    if !filter.isEmpty {
                        Button("Clear", systemImage: "xmark.circle.fill") { filter = "" }
                            .labelStyle(.iconOnly).foregroundStyle(Theme.secondary)
                    }
                }.padding(.horizontal, 12).frame(minHeight: 44)
                    .background(Theme.control, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 14).padding(.vertical, 6)
            }
            if rows.isEmpty && !filter.isEmpty {
                ContentUnavailableView.search(text: filter)
            } else {
                list(rows)
            }
        }
        .task(id: saved.revision) {
            let turns = saved.record.content.conversation?.turns ?? []
            var map = [String: DiscussionEntry]()
            for (number, turn) in turns.enumerated() {
                if Task.isCancelled { return }
                map[turn.id.uuidString] = DiscussionEntry(turn, at: number)
            }
            entries = map
        }
    }

    private func select(_ item: ReadingOutline.Item) {
        outline.jump(item)
        filter = ""
        close()
    }

    private func list(_ rows: [ReadingOutline.Item]) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(rows) { item in
                        let active = item.id == outline.active
                        Button {
                            select(item)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                if let caption = item.caption {
                                    Text(mathLabel: caption).font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                                }
                                Text(mathLabel: item.title)
                                    .font(item.nested ? .footnote : .subheadline.weight(.medium))
                                    .lineLimit(item.nested ? 3 : 2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .foregroundStyle(active ? Theme.accent : Theme.ink)
                            .padding(.leading, item.nested ? 24 : 12).padding(.trailing, 12)
                            .padding(.vertical, item.nested ? 8 : 11)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .background(active ? Theme.mist : Color.clear, in: RoundedRectangle(cornerRadius: 10))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .id(item.id)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 18)
            }
            .foregroundStyle(Theme.ink)
            .onAppear { scroll.scrollTo(outline.active, anchor: .center) }
            .onChange(of: outline.active) { _, id in if filter.isEmpty { scroll.scrollTo(id) } }
            .onChange(of: filter) { _, value in
                if value.isEmpty { scroll.scrollTo(outline.active, anchor: .center) }
                else if let id = rows.first?.id { scroll.scrollTo(id, anchor: .top) }
            }
        }
    }
}

struct StudyLinks: View {
    @Environment(MobileWorkspace.self) private var workspace
    let saved: Saved

    var body: some View {
        Page(maxWidth: 760) {
            NavigationLink(value: Destination.map(saved.ref, saved.record.goals.first)) {
                Label("Show map", systemImage: Shelf.map.icon)
                    .frame(minHeight: 44)
            }
            if let tags = saved.record.tags.joined(separator: " · ").nonempty { Subtitle(tags) }
            switch saved.record.content {
            case .note(let note):
                let sources = distinct(note.sources + note.blocks.flatMap(\.citations))
                if !sources.isEmpty {
                    SectionTitle("Cited passages")
                    references(sources)
                }
                let premises = note.blocks.flatMap(\.premises)
                if !premises.isEmpty {
                    SectionTitle("Premises")
                    ForEach(premises) { premise in
                        Panel { ReferenceLink(reference: premise.current); Subtitle(premise.reason) }
                    }
                }
            case .conversation(let chat):
                if let origin = chat.origin {
                    SectionTitle("Exploring from")
                    ReferenceLink(reference: origin)
                }
                ForEach(Array(chat.turns.enumerated()), id: \.element.id) { index, turn in
                    let passages = distinct([turn.passage, turn.annotation].compactMap { $0 } + (turn.companions ?? []))
                    if !passages.isEmpty || !turn.context.isEmpty {
                        Panel {
                            SectionTitle("Question \(index + 1)")
                            Subtitle(turn.question.clipped(160))
                            references(passages)
                            if !turn.context.isEmpty {
                                DisclosureGroup("Saved context") { references(distinct(turn.context)) }
                            }
                        }
                    }
                }
            default: EmptyView()
            }
            let related = workspace.state.links(for: saved.id)
            if !related.isEmpty {
                SectionTitle("Connections")
                ForEach(related) { item in
                    NavigationLink(value: Destination.record(item.id)) { EntryRow(saved: item) }.buttonStyle(.plain)
                }
            }
        }
        .navigationTitle("Sources and connections")
        .toolbar { JumpButton(title: "Links") }
    }

    private func references(_ values: [Reference]) -> some View {
        ForEach(values, id: \.self) { reference in ReferenceLink(reference: reference) }
    }

    private func distinct(_ values: [Reference]) -> [Reference] {
        var seen = Set<Reference>()
        return values.filter { seen.insert($0).inserted }
    }
}

struct ReadingSizeControls: View {
    @AppStorage("readingTextStep") private var step = 0

    var body: some View {
        ControlGroup {
            Button("Smaller text", systemImage: "textformat.size.smaller") { step -= 1 }.disabled(step <= -2)
            Button("Reset size", systemImage: "arrow.counterclockwise") { step = 0 }.disabled(step == 0)
            Button("Larger text", systemImage: "textformat.size.larger") { step += 1 }.disabled(step >= 5)
        }
    }
}
