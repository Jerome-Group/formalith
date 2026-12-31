import SwiftUI

struct NavigatorMenu: View {
    @EnvironmentObject var desk: Desk
    let compact: Bool
    var body: some View {
        Menu {
            Picker("Navigator", selection: $desk.navigation.selected) {
                ForEach(desk.navigation.profiles) { profile in Text(mathLabel: profile.title).tag(profile.id) }
            }.pickerStyle(.inline)
            Button("Customize navigator…") { desk.panel = .navigator }
            if !desk.navigation.current.shortcuts.isEmpty {
                Divider()
                ForEach(desk.navigation.current.shortcuts, id: \.self) { ref in
                    Button(desk.state.shortcutName(ref)) { desk.visitShortcut(ref) }
                }
            }
        } label: {
            HStack(spacing: 7) {
                MenuGlyph("Navigator views", "rectangle.3.group").frame(width: 17)
                if !compact {
                    Text(mathLabel: desk.navigation.current.title).lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.down").font(.caption2)
                }
            }.foregroundStyle(Color.jade).padding(.horizontal, compact ? 0 : 8).frame(height: 26)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden)
            .help("Navigator views").accessibilityLabel("Navigator views").accessibilityValue(desk.navigation.current.title)
    }
}

struct ShortcutMenu: View {
    @EnvironmentObject var desk: Desk
    let item: Saved

    var body: some View {
        Menu {
            Text(mathLabel: desk.navigation.current.title)
            option("document", item.ref)
            if let note = item.record.content.note,
               let part = note.blocks.first(where: { $0.id == desk.activeBlock }) ?? note.blocks.first {
                option("section", item.reference(block: part.id))
            }
            if let source = item.record.content.source, source.isPDF {
                let key = desk.viewKey("page." + item.id.uuidString, goalID: desk.goal)
                let number = max(1, UserDefaults.standard.integer(forKey: key))
                option("page \(number)", item.reference(page: number))
                if let unit = source.units.last(where: { $0.first <= number && number <= $0.last }) {
                    option(unit.title, item.reference(page: unit.first, unit: unit.id))
                }
            }
            if let project = item.record.content.project, let name = desk.currentFile(item.id),
               project.files[name] != nil {
                option(name, item.reference(file: name))
            }
            Divider()
            Button("Organize bookmarks…") { desk.panel = .navigator }
        } label: {
            MenuGlyph("Bookmarks", desk.navigation.current.shortcuts.contains { $0.record == item.id } ? "bookmark.fill" : "bookmark")
                .frame(width: 25)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Bookmarks")
            .accessibilityLabel("Bookmarks").accessibilityValue(desk.navigation.current.title)
    }

    private func option(_ title: String, _ ref: Reference) -> some View {
        let saved = desk.navigation.current.shortcuts.contains { $0.sameDestination(as: ref) }
        return Button((saved ? "Remove bookmark for " : "Bookmark ") + title) { desk.toggleShortcut(ref) }
    }
}

struct NavigatorSettings: View {
    @EnvironmentObject var desk: Desk
    @State private var drafts = NavigationSet()
    @State private var start = NavigationSet()
    private var view: NavigationSet.Profile { drafts.current }
    private var standard: NavigationSet.Profile? { NavigationSet().profiles.first { $0.id == view.id } }
    private var invalid: Bool {
        let names = drafts.profiles.compactMap { $0.title.nonempty?.lowercased() }
        return Set(names).count != drafts.profiles.count || desk.navigation != start
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            SheetTop("Navigator views")
            HStack {
                Picker("Edit", selection: $drafts.selected) {
                    ForEach(drafts.profiles) { item in Text(mathLabel: item.title).tag(item.id) }
                }
                Button("Duplicate") {
                    var copy = view
                    copy.id = UUID().uuidString
                    copy.title += " copy"
                    drafts.current = copy
                }
                if let standard {
                    Button("Reset filters") {
                        var reset = standard
                        reset.shortcuts = view.shortcuts
                        drafts.current = reset
                    }
                } else {
                    Button("Remove view", role: .destructive) {
                        let key = drafts.selected
                        drafts.selected = "goals"
                        drafts.profiles.removeAll { $0.id == key }
                    }
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 10) {
                GridRow { Text("View name"); TextField("Name", text: $drafts.current.title) }
                GridRow {
                    Text("Show first")
                    Picker("Show first", selection: $drafts.current.subjectsFirst) {
                        Text("Work goals").tag(false)
                        Text("Subjects").tag(true)
                    }.labelsHidden().pickerStyle(.segmented)
                }
                GridRow {
                    Text("Group goals")
                    Picker("Group goals", selection: $drafts.current.grouping) {
                        ForEach(NavigationSet.Profile.Grouping.allCases, id: \.self) { Text($0.rawValue) }
                    }.labelsHidden().pickerStyle(.segmented)
                }
                GridRow {
                    Text("Goal type")
                    Picker("Goal type", selection: $drafts.current.focus) {
                        Text("Any").tag(Goal.Kind?.none)
                        ForEach(Goal.Kind.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                    }.labelsHidden()
                }
                GridRow { Text("Subject or goal tag"); TextField("All tags", text: $drafts.current.tag) }
            }.textFieldStyle(.roundedBorder)
            let goals = desk.state.records(.goal).filter(view.includes).count
            let subjects = desk.state.records(.subject).filter(view.includes).count
            Text("\(goals) work goals · \(subjects) subjects. Filters only change what appears in this navigator on this Mac.")
                .foregroundStyle(.secondary).font(.callout)
            SectionTitle("Bookmarks", view.shortcuts.count)
            if view.shortcuts.isEmpty {
                Text("Use the bookmark menu in a document to save a page, unit, section or file here.").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(Array(view.shortcuts.enumerated()), id: \.element) { index, ref in
                            HStack {
                                if desk.state.shortcut(ref) == nil { Badge("Historical", .rust) }
                                Text(desk.state.shortcutName(ref)).lineLimit(1)
                                Spacer()
                                Glyph("Move up", "arrow.up") { move(ref, by: -1) }.disabled(index == 0)
                                Glyph("Move down", "arrow.down") { move(ref, by: 1) }.disabled(index + 1 == view.shortcuts.count)
                                Glyph("Remove bookmark", "minus.circle") { drafts.current.shortcuts.removeAll { $0 == ref } }
                            }
                        }
                    }
                }.frame(maxHeight: 145)
            }
            HStack {
                if invalid {
                    Text(desk.navigation == start ? "Each view needs a unique name." : "Views changed. Reopen to edit.")
                        .foregroundStyle(Color.rust)
                }
                Spacer()
                Button("Cancel") { desk.panel = nil }.keyboardShortcut(.cancelAction)
                Button("Save and use") {
                    desk.navigation = drafts
                    desk.panel = nil
                }.keyboardShortcut(.defaultAction).disabled(invalid)
            }
        }.sheetSurface(615).onAppear { drafts = desk.navigation; start = desk.navigation }
    }

    private func move(_ ref: Reference, by delta: Int) {
        guard let index = view.shortcuts.firstIndex(of: ref), view.shortcuts.indices.contains(index + delta) else { return }
        drafts.current.shortcuts.swapAt(index, index + delta)
    }
}
