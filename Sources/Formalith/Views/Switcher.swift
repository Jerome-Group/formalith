import SwiftUI

enum SwitcherScope: String, CaseIterable { case document = "Go to", commands = "Commands" }

struct Switcher: View {
    @EnvironmentObject private var desk: Desk
    @State var scope: SwitcherScope
    @State private var query = ""
    @State private var selected = 0
    @State private var places = [Place]()

    private struct Row {
        let icon: String
        let title: String
        let detail: String
        let perform: () -> Void
        init(_ icon: String, _ title: String, _ detail: String = "", action: @escaping () -> Void) {
            self.icon = icon
            self.title = title
            self.detail = detail
            perform = action
        }
    }

    private var rows: [Row] {
        var rows = [Row]()
        if scope == .document, let item = desk.selected {
            let options = Place.numbered(query.trimmed, in: item, file: desk.currentFile(item.id))
            rows = (options ?? places).map { place in
                Row(item.kind.symbol, place.title, place.detail) { go(place.target) }
            }
            if options != nil { return rows }
        } else if scope == .commands {
            rows = commands
        }
        if scope == .document {
            for shortcut in desk.navigation.current.shortcuts {
                rows.append(Row("bookmark", desk.state.shortcutName(shortcut), "Bookmark") { desk.visitShortcut(shortcut) })
            }
            for screen in desk.tabs.reversed() where screen != desk.location.screen {
                rows.append(Row(screen.symbol(desk.state), screen.title(desk.state), "Open tab") { desk.visit(screen) })
            }
        }
        let terms = query.split(whereSeparator: \.isWhitespace)
        if !terms.isEmpty {
            rows = rows.filter { row in
                terms.allSatisfy { term in
                    row.title.localizedCaseInsensitiveContains(String(term)) || row.detail.localizedCaseInsensitiveContains(String(term))
                }
            }
        }
        return rows
    }

    private var commands: [Row] {
        var rows = [
            Row("magnifyingglass", "Search workspace", "⌘K") { desk.panel = .search("") },
            Row("square.grid.2x2", "Workspaces", "⌘2") { desk.showWorkspaces() },
            Row("bubble.left", "Focus agent", "⌘J") { desk.focusAgent() },
            Row("square.and.pencil", "New chat", "⇧⌘N") { desk.newChat() },
            Row("paperclip", "Context and attachments") { desk.panel = .context },
            Row("note.text", "Collect study material") { desk.panel = .gather(desk.activeChat) }
        ]
        if let item = desk.selected {
            rows.append(Row("square.and.arrow.up", "Export \(item.title)", "⇧⌘E") { desk.panel = .export(item) })
            rows.append(Row("clock", "Version history") { desk.inspect = true; desk.inspector = .history })
            if item.canPin { rows.append(Row("pin", "Pin \(item.title) beside another document") { desk.pin(item.id) }) }
        }
        if desk.layout.pinned != nil {
            rows.append(Row("pin.slash", "Unpin document") { desk.layout.pinned = nil })
            if desk.sideDocument != nil { rows.append(Row("arrow.left.arrow.right", "Swap panes") { desk.swapPanes() }) }
        }
        for screen in [.home, .inbox, .calculator, .map(desk.goal), .discover, .settings] + CollectionView.allCases.map(Screen.collection) {
            rows.append(Row(screen.symbol(desk.state), screen.title(desk.state), "View") { desk.visit(screen) })
        }
        for kind in Kind.creatable where kind != .conversation {
            rows.append(Row(kind.symbol, "New \(kind.label)…", "Create") { desk.begin(kind) })
        }
        rows.append(Row("sidebar.left", "Configure navigator") { desk.panel = .navigator })
        rows.append(Row("arrow.up.left.and.arrow.down.right", desk.focusMode ? "Exit focus" : "Focus document", "⇧⌘\\") { desk.focusMode.toggle() })
        rows.append(Row("rectangle.split.3x1", "Use automatic layout") { desk.panelChoices = PanelChoices(); desk.focusMode = false })
        rows.append(Row("arrow.triangle.2.circlepath", "Import from Overleaf or Git…") { desk.panel = .exchange(nil) })
        rows.append(Row("list.bullet", "Running tasks") { desk.panel = .jobs })
        return rows
    }

    private func go(_ ref: Reference) {
        if let file = ref.file, let item = desk.selected, ref.record == item.id {
            desk.session(item.id).jump(file, line: ref.line ?? 1)
        } else {
            desk.follow(desk.state.readingLocation(ref) ?? ref)
        }
    }

    private func choose(_ row: Row) {
        desk.panel = nil
        DispatchQueue.main.async { row.perform() }
    }

    var body: some View {
        let values = rows
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: scope == .commands ? "command" : "arrow.turn.down.right").foregroundStyle(Color.jade)
                SwitcherField(query: $query,
                              prompt: scope == .commands ? "Find an action" : "Page, section, symbol, file or file:line",
                              move: { selected = min(max(0, selected + $0), max(0, values.count - 1)) },
                              submit: { if values.indices.contains(selected) { choose(values[selected]) } })
                Picker("Mode", selection: $scope) {
                    ForEach(SwitcherScope.allCases, id: \.self) { Text($0.rawValue) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Glyph("Close", "xmark.circle.fill") { desk.panel = nil }.keyboardShortcut(.cancelAction)
            }
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if values.isEmpty { Empty("No destination", "Check the number or search the whole workspace with ⌘K.") }
                        ForEach(values.indices, id: \.self) { index in
                            let row = values[index]
                            Button { choose(row) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: row.icon).frame(width: 18).foregroundStyle(Color.jade)
                                    Text(mathLabel: row.title).lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength: 8)
                                    Text(row.detail).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                                    if selected == index { Image(systemName: "return").foregroundStyle(Color.jade) }
                                }.padding(8).background(selected == index ? Color.chalk : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).id(index)
                        }
                    }
                }.onChange(of: selected) { _, index in proxy.scrollTo(index) }
            }.frame(height: min(420, desk.viewport.height * 0.53))
            Divider()
            HStack {
                Text(mathLabel: scope == .document ? desk.selected?.title ?? "Open tabs and bookmarks" : "Workspace actions").lineLimit(1)
                Spacer()
                Text("↑ ↓  Select      ↵  Open      Esc  Cancel")
            }.font(.caption).foregroundStyle(.secondary)
        }.sheetSurface(692, padding: 14)
            .onChange(of: query) { selected = 0 }
            .onChange(of: scope) { query = ""; selected = 0 }
            .task(id: desk.selected?.revision) {
                guard let item = desk.selected else { return }
                let outline = await Task.detached(priority: .userInitiated) { Place.outline(item) }.value
                if !Task.isCancelled { places = outline }
            }
    }
}

struct SwitcherField: NSViewRepresentable {
    @Binding var query: String
    let prompt: String
    let move: (Int) -> Void
    let submit: () -> Void

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 16)
        field.delegate = context.coordinator
        field.cell?.isScrollable = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.control = self
        field.placeholderString = prompt
        if field.stringValue != query { field.stringValue = query }
    }

    func makeCoordinator() -> Delegate { Delegate(self) }

    final class Delegate: NSObject, NSTextFieldDelegate {
        var control: SwitcherField
        init(_ control: SwitcherField) { self.control = control }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { control.query = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch commandSelector {
            case #selector(NSResponder.moveUp(_:)): self.control.move(-1)
            case #selector(NSResponder.moveDown(_:)): self.control.move(1)
            case #selector(NSResponder.insertNewline(_:)): self.control.submit()
            default: return false
            }
            return true
        }
    }
}
