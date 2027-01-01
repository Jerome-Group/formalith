import SwiftUI

enum CollectionView: String, CaseIterable, Hashable {
    case library = "Library", notes = "Notes", questions = "Questions", writing = "Manuscripts"
    case lab = "Lab", conversations = "Conversations", runs = "Results", archive = "Archive"

    var title: String {
        switch self {
        case .library: "Sources"
        case .questions: "Exercises"
        case .conversations: "Chats"
        case .lab: "Lab & proofs"
        default: rawValue
        }
    }

    var symbol: String {
        switch self {
        case .library: return "books.vertical"
        case .notes: return "note.text"
        case .questions: return "questionmark.bubble"
        case .writing: return "doc.richtext"
        case .lab: return "function"
        case .conversations: return "bubble.left.and.bubble.right"
        case .runs: return "checklist"
        case .archive: return "archivebox"
        }
    }

    var add: [Kind] {
        switch self {
        case .library: return [.source]
        case .notes: return [.note]
        case .questions: return [.exercise]
        case .writing: return [.manuscript]
        case .lab: return [.lean, .notebook, .python, .sage]
        case .conversations: return [.conversation]
        case .runs, .archive: return []
        }
    }

    func accepts(_ record: Record) -> Bool {
        if self == .archive { return record.archived }
        if record.archived { return false }
        if self == .runs { return record.kind == .result }
        if self == .notes && record.kind == .annotation { return true }
        return add.contains(record.kind)
    }
}

extension Kind {
    var label: String {
        switch self {
        case .lean: return "Lean proof"
        case .goal: return "Work goal"
        case .manuscript: return "LaTeX manuscript"
        case .sage: return "SageMath"
        case .exercise: return "Exercise"
        case .relation: return "Link"
        case .conversation: return "Chat"
        case .result: return "Result"
        default: return rawValue.capitalized
        }
    }

    var symbol: String {
        switch self {
        case .goal: return "scope"
        case .subject: return "square.grid.2x2"
        case .annotation: return "highlighter"
        case .conversation: return "bubble.left"
        case .exercise: return "questionmark.diamond"
        case .note: return "note.text"
        case .relation: return "point.3.connected.trianglepath.dotted"
        case .source: return "book"
        case .manuscript: return "doc.richtext"
        case .lean: return "checkmark.seal"
        case .python: return "chevron.left.forwardslash.chevron.right"
        case .sage: return "function"
        case .notebook: return "book.closed"
        case .result: return "terminal"
        case .proposal: return "doc.badge.clock"
        }
    }

    static let creatable: [Kind] = [.goal, .subject, .source, .note, .conversation, .exercise, .manuscript, .lean, .notebook, .python, .sage]
}

enum Screen: Hashable {
    case home, item(UUID), map(UUID?), collection(CollectionView), inbox, discover, calculator, settings

    var record: UUID? {
        if case .item(let id) = self { return id }
        return nil
    }

    func title(_ state: LibraryState) -> String {
        switch self {
        case .home: return "Workspace"
        case .item(let id): return state.current[id]?.title ?? "Unavailable"
        case .map: return "Attention map"
        case .collection(let type): return type.title
        case .inbox: return "Review"
        case .discover: return "Find literature"
        case .calculator: return "Calculator"
        case .settings: return "Settings"
        }
    }

    func symbol(_ state: LibraryState) -> String {
        switch self {
        case .home: return "house"
        case .item(let id): return state.current[id]?.kind.symbol ?? "questionmark"
        case .map: return "point.3.connected.trianglepath.dotted"
        case .collection(let type): return type.symbol
        case .inbox: return "tray.full"
        case .discover: return "globe"
        case .calculator: return "plus.forwardslash.minus"
        case .settings: return "gearshape"
        }
    }
}

enum Inspector: String, CaseIterable, Codable {
    case chat = "Agent", marks = "Notes", details = "Details", history = "History"
}

enum Panel: Identifiable {
    case usage(UUID?, request: UUID? = nil), nearby, joinMac, workspaces
    case citation(InlineLink)
    case drawing(SketchDraft)
    case switcher(SwitcherScope)
    case edition(Saved, Source.EditionLink)
    case exchange(Saved?), request(Turn, AgentTrace)
    case readingPath(Saved), readingHistory(Reference), gather(UUID?), navigator, search(String), create(Kind, subject: UUID? = nil), annotation(Reference), connect(Reference), inspect(String, String)
    case change(Saved, Saved, Reference)
    case previous(Saved, Reference), context, jobs, merge(UUID), premises(UUID, UUID), export(Saved), importFiles([URL])
    var id: String {
        if case .drawing(let draft) = self { return "drawing/" + draft.id.uuidString }
        if case .edition(let item, let link) = self { return "edition/" + item.revision + link.id }
        if case .request(let turn, _) = self { return "request/" + turn.id.uuidString }
        return String(describing: self).clipped(64)
    }
}

struct Location: Hashable {
    var screen: Screen = .home
    var goal: UUID?
    var anchor: Reference?
}

struct ReferenceReading {
    let item: Saved
    let ref: Reference
    let fromInspector: Bool

    init(_ ref: Reference, library: Library, fromInspector: Bool) throws {
        self.fromInspector = fromInspector
        let item = try library.dereference(ref)
        guard item.contains(ref) else { throw Problem.message("This position is missing in the cited version.") }
        self.item = item
        self.ref = ref
    }
}

struct Visit {
    var destination: Location
    var chat: UUID?
    var inspector: Inspector
    var viewport: ReadingViewport?
    var reference: ReferenceReading?
}

struct Job: Identifiable {
    let id: UUID
    let label: String
    let started = Date()
    let record: UUID?
    let cancel: () -> Void
}

struct Notice: Identifiable {
    let id = UUID()
    var title: String
    var message: String
}

extension LibraryState {
    var proposals: [Saved] { records(.proposal).filter { if case .proposal(let p) = $0.record.content { return p.state == .waiting }; return false } }
    var reviewCount: Int { reviewSteps.count + proposals.count + conflicts.count + pending.count + citationReviews.count + pageReviews.count }
    func name(_ id: UUID?) -> String { id.flatMap { current[$0]?.title } ?? "All work" }
    func caption(_ ref: Reference) -> String {
        if let saved = current[ref.record], saved.revision == ref.revision { return saved.caption(for: ref) }
        let name = ref.sourceTitle ?? current[ref.record]?.title ?? "Unavailable"
        return [name, ref.locator.nonempty, available(ref) ? "Earlier version" : "Unavailable"]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

extension Desk {
    var attentionScreen: Screen {
        if case .map = location.screen { return location.screen }
        guard let selected, ![.proposal, .relation].contains(selected.kind), !selected.record.archived else { return .map(goal) }
        return .map(selected.id)
    }

    private var here: Visit {
        var destination = location
        if let item = selected, let source = item.record.content.source, source.isPDF,
           let page = readingPages[item.id], destination.anchor?.page != page {
            destination.anchor = item.reference(page: page, unit: source.uniqueUnit(on: page)?.id)
        }
        let viewport = destination.anchor.flatMap { readingViewport?($0) }
        return Visit(destination: destination, chat: activeChat, inspector: inspector, viewport: viewport, reference: referencePane)
    }

    var continuation: Saved? {
        guard let lastOpened, let item = state.current[lastOpened], !item.record.archived,
              state.waiting[lastOpened] == nil, state.conflicts[lastOpened] == nil else { return nil }
        return item
    }

    func resumeLastVisit() {
        guard let item = continuation else { return }
        if let previous = backStack.last(where: { $0.destination.screen.record == item.id }),
           previous.destination.anchor.map({ $0.revision == item.revision }) ?? true {
            backStack.append(here)
            if backStack.count > 160 { backStack.removeFirst() }
            forwardStack.removeAll()
            restore(previous)
        } else {
            visit(.item(item.id))
        }
    }

    private func restore(_ visit: Visit) {
        let changed = location.screen != visit.destination.screen
        navigate(visit.destination)
        referencePane = visit.reference
        if changed { returningViewport = visit.viewport }
        if (visit.chat == nil && pendingCourseChat == nil) || visit.chat.flatMap({ state.current[$0] })?.record.archived == false {
            switchChat(visit.chat, in: goal)
        }
        inspector = visit.inspector
        saveArrangement()
    }

    func visit(_ screen: Screen, goal explicit: UUID? = nil, anchor: Reference? = nil) {
        var next = Location(screen: screen, goal: explicit ?? goal, anchor: anchor)
        if let id = screen.record, let item = state.current[id] {
            if item.kind == .goal { next.goal = id }
            else if item.kind == .subject { next.goal = nil }
            else if explicit == nil && (!item.record.belongs(to: next.goal) || next.goal == nil) { next.goal = item.record.goals.first }
        }
        if screen == .home { next.goal = nil }
        if case .map(let root) = screen {
            let item = root.flatMap { state.current[$0] }
            if item?.kind == .goal { next.goal = root }
            else if item?.kind == .subject || root == nil { next.goal = nil }
            else if next.goal == nil || item?.record.belongs(to: next.goal) != true {
                next.goal = item?.record.goals.first
            }
        }
        if location != next || referencePane != nil {
            backStack.append(here)
            if backStack.count > 160 { backStack.removeFirst() }
            forwardStack.removeAll()
        }
        navigate(next)
    }

    func back() {
        guard let target = backStack.popLast() else { return }
        forwardStack.append(here)
        restore(target)
    }

    func forward() {
        guard let target = forwardStack.popLast() else { return }
        backStack.append(here)
        restore(target)
    }

    func close(_ screen: Screen) {
        endSession(screen)
        if screen.record == layout.pinned { layout.pinned = nil }
        if lastDocument == screen.record { lastDocument = nil }
        tabs.removeAll { $0 == screen }
        if screen == location.screen { visit(tabs.last ?? .home) }
    }

    private func navigate(_ next: Location) {
        referencePane = nil
        returningViewport = nil
        if next != location { highlight = nil }
        if next.goal != goal {
            saveArrangement()
            loadArrangement(next.goal)
        }
        if let ref = next.anchor, ref.record == next.screen.record, let page = ref.page {
            readingPages[ref.record] = page
        }
        if location.screen != next.screen || location.anchor != next.anchor {
            activeBlock = next.anchor?.block
        }
        if isWorkspaceChat, next.screen.record != activeChat, next.screen.record.flatMap({ state.current[$0]?.kind }) != .conversation {
            switchChat(defaultChat(next.goal)?.id, in: next.goal)
        }
        if pendingCourseChat != nil, next.screen.record.flatMap({ state.current[$0]?.kind }) != .exercise {
            switchChat(defaultChat(next.goal)?.id, in: next.goal)
        }
        location = next
        if let id = next.screen.record, let item = state.current[id] {
            if item.kind == .conversation {
                switchChat(id, in: next.goal)
                inspector = .chat
            }
            if item.kind == .exercise, let goal = next.goal, state.current[goal]?.record.content.goal?.kind == .course {
                let discussion = try? CourseDiscussion.practice(item, goal: goal, in: state)
                switchChat(discussion?.existing?.id, in: goal, pending: discussion?.existing == nil ? discussion?.record : nil)
            }
            if item.canPin { lastDocument = id }
        }
        if case .item = next.screen, !tabs.contains(next.screen) { tabs.append(next.screen) }
        if tabs.count > 16, let first = tabs.firstIndex(where: { $0.record != layout.pinned && $0 != next.screen }) {
            endSession(tabs.remove(at: first))
        }
        remember()
    }

    func selectSection(_ block: UUID, in item: Saved) {
        guard selected?.id == item.id, item.record.content.note?.blocks.contains(where: { $0.id == block }) == true else { return }
        activeBlock = block
        if location.anchor?.block != block { location.anchor = item.reference(block: block) }
    }

    func openReference(_ ref: Reference, fromInspector: Bool = false) {
        guard let selected, selected.id != ref.record,
              ![.goal, .subject].contains(selected.kind),
              let target = state.current[ref.record],
              ![.goal, .subject, .proposal, .relation].contains(target.kind) else { follow(ref); return }
        if selected.kind == .exercise, ref.quote.isEmpty, ref.region == nil,
           let previous = backStack.last?.destination.anchor, ref.sharesReadingPage(with: previous) {
            follow(ref)
            return
        }
        attempt {
            let reading = try ReferenceReading(ref, library: store(), fromInspector: fromInspector)
            panel = nil
            guard referencePane?.ref != ref else { return }
            backStack.append(here)
            if backStack.count > 160 { backStack.removeFirst() }
            forwardStack.removeAll()
            referencePane = reading
        }
    }

    func closeReference() {
        guard referencePane != nil else { return }
        while let last = backStack.last, last.destination.screen == location.screen {
            backStack.removeLast()
            if last.reference == nil { break }
        }
        referencePane = nil
    }

    func openCitation(_ link: InlineLink, fromInspector: Bool = false) {
        switch link.status(in: state) {
        case .current:
            if let target = link.resolved { openReference(target, fromInspector: fromInspector) }
        case .earlier:
            guard let target = link.resolved else { return }
            if selected?.id != target.record { openReference(target, fromInspector: fromInspector); return }
            if let latest = state.readingLocation(target), latest.unit == target.unit,
               let cited = try? store().dereference(target), cited.contains(target),
               let source = cited.record.content.source, source == state.current[target.record]?.record.content.source {
                follow(latest)
            } else { follow(target) }
        case .missing, .ambiguous: panel = .citation(link)
        }
    }

    func follow(_ ref: Reference, in goal: UUID? = nil) {
        if state.current[ref.record]?.revision == ref.revision {
            panel = nil
            if selected?.kind == .exercise, let previous = backStack.last?.destination,
               let page = previous.anchor, previous.screen == .item(ref.record),
               goal == nil || goal == previous.goal, ref.sharesReadingPage(with: page),
               ref.quote.isEmpty, ref.region == nil {
                back()
            } else if ref.page != nil, sideDocument?.id == ref.record {
                focusSource.send(ref)
            } else if let page = ref.page, location.screen.record == ref.record, location.anchor == ref {
                if readingPages[ref.record] != page {
                    backStack.append(here)
                    forwardStack.removeAll()
                    readingPages[ref.record] = page
                }
                focusSource.send(ref)
            } else {
                visit(.item(ref.record), goal: goal, anchor: ref)
            }
        } else {
            attempt {
                let old = try store().dereference(ref)
                guard old.contains(ref) else { throw Problem.message("This position is missing in the cited version.") }
                panel = .previous(old, ref)
            }
        }
    }

    func defaultChat(_ goal: UUID?) -> Saved? {
        state.records(.conversation).first { item in
            if item.record.content.conversation?.workspace == true { return false }
            if let goal { return item.record.goals.contains(goal) }
            return item.record.goals.isEmpty
        }
    }
}
