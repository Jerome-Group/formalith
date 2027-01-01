import SwiftUI

struct PaneLayout: Codable, Equatable {
    enum Axis: String, CaseIterable, Codable { case automatic = "Automatic", columns = "Side by side", rows = "Stacked" }
    var pinned: UUID?
    var axis = Axis.automatic
    var leading = true
    var fraction = 0.43
    var panels: [String: PanelChoices]?
    var inspector = Inspector.chat
}

struct Arrangement: Codable, Equatable {
    var layout = PaneLayout()
    var tabs: [UUID] = []
    var last: UUID?
    var chat: UUID?
}

struct ComposerKey: Hashable {
    var goal: UUID?
    var chat: UUID?
}

struct UnsentMessage {
    var text: String
    var mode: TutorMode
    var attachment: Reference?
    var sketch: Reference?
    var drawing: SketchDraft?
    var replyingTo: Reference?
    var readings: [Reference]
    var additional: Set<UUID>
    var excluded: Set<UUID>
    var access: AgentOptions.Access
    var literature: Bool
    var retryOf: UUID?
    var prepared: Turn?
}

extension Saved {
    var canPin: Bool {
        !record.archived && [.note, .source, .manuscript, .annotation, .exercise, .result, .lean, .python, .sage, .notebook].contains(kind)
    }
}

extension Desk {
    var sideDocument: Saved? {
        guard !focusMode, let id = layout.pinned, id != location.screen.record,
              let saved = state.current[id], saved.canPin, selected != nil else { return nil }
        return saved
    }

    func viewKey(_ key: String, goalID: UUID?) -> String {
        "layout.\(library?.id.uuidString ?? "-").\(goalID?.uuidString ?? "all").\(key)"
    }

    var arrangement: Arrangement {
        Arrangement(layout: layout, tabs: tabs.compactMap(\.record), last: lastDocument, chat: activeChat)
    }

    func saveArrangement() {
        guard library != nil, let data = try? Codec.encode(arrangement) else { return }
        UserDefaults.standard.set(data, forKey: viewKey("panes", goalID: goal))
    }

    func loadArrangement(_ id: UUID?) {
        let saved = UserDefaults.standard.data(forKey: viewKey("panes", goalID: id))
            .flatMap { try? Codec.decode(Arrangement.self, $0) } ?? Arrangement()
        layout = saved.layout
        if let pin = layout.pinned, state.current[pin]?.canPin != true { layout.pinned = nil }
        var seen: Set<UUID> = []
        tabs = saved.tabs.compactMap { key in
            guard seen.insert(key).inserted, let record = state.current[key], !record.record.archived else { return nil }
            return Screen.item(key)
        }
        lastDocument = saved.last.flatMap { state.current[$0]?.canPin == true ? $0 : nil }
        let chat = saved.chat.flatMap { state.current[$0] }
        let suitable = chat?.kind == .conversation && chat?.record.archived == false &&
            (id.map { chat?.record.goals.contains($0) == true } ?? (chat?.record.goals.isEmpty == true))
        switchChat(suitable ? chat?.id : defaultChat(id)?.id, in: id)
    }

    func switchChat(_ id: UUID?, in nextGoal: UUID?, pending: Record? = nil) {
        guard activeChat != id || goal != nextGoal || pendingCourseChat?.id != pending?.id else { return }
        if highlight?.record == activeChat { highlight = nil }
        let key = composerKey
        if !composer.isEmpty || attachment != nil || sketch != nil || drawing != nil || !extraContext.isEmpty || !excludedContext.isEmpty || access != AgentOptions.defaultAccess || literature || replyingTo != nil || !readAlong.isEmpty {
            unsent[key] = UnsentMessage(text: composer, mode: mode, attachment: attachment, sketch: sketch, drawing: drawing, replyingTo: replyingTo, readings: readAlong, additional: extraContext, excluded: excludedContext, access: access, literature: literature, retryOf: retryOf, prepared: preparedQuestion)
        } else {
            unsent[key] = nil
        }
        let draft = unsent.removeValue(forKey: ComposerKey(goal: nextGoal, chat: id ?? pending?.id))
        pendingCourseChat = pending
        activeChat = id
        linkedWorkspaces = []
        retryOf = draft?.retryOf
        access = draft?.access ?? AgentOptions.defaultAccess
        literature = draft?.literature ?? false
        mode = draft?.mode ?? chat?.record.content.conversation?.mode ?? .discuss
        composer = draft?.text ?? ""
        preparedQuestion = draft?.prepared
        attachment = draft?.attachment
        sketch = draft?.sketch
        drawing = draft?.drawing
        extraContext = draft?.additional ?? []
        excludedContext = draft?.excluded ?? []
        replyingTo = draft?.replyingTo
        readAlong = draft?.readings ?? []
    }

    func pin(_ id: UUID) {
        guard state.current[id]?.canPin == true else { return }
        focusMode = false
        layout.pinned = id
        if !tabs.contains(.item(id)) { tabs.append(.item(id)) }
        if selected?.id == id {
            if let other = tabs.reversed().first(where: { $0 != .item(id) }) {
                visit(other, goal: goal)
            } else if let goal {
                visit(.item(goal))
            } else {
                tell("Choose another document to read them together.")
            }
        }
    }

    func swapPanes() {
        guard let companion = sideDocument, let front = selected else { return }
        layout.pinned = front.canPin ? front.id : nil
        layout.leading.toggle()
        layout.fraction = 1 - layout.fraction
        visit(.item(companion.id), goal: goal)
    }
}
