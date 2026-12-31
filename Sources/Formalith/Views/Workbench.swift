import SwiftUI

struct Workbench: View {
    @EnvironmentObject private var desk: Desk
    @Environment(\.openWindow) private var openWindow
    @AppStorage("interface.font") private var interfaceSize = TextSize.interface
    @State private var dropTarget = false

    var body: some View {
        VStack(spacing: 0) {
            if desk.location.screen == .settings {
                Preferences()
            } else if desk.library == nil {
                Welcome()
            } else {
                WorkspaceBar()
                WorkspaceColumns {
                    VStack(spacing: 0) {
                        if !desk.tabs.isEmpty { DocumentTabs() }
                        ReadingPanes { Destination().id(desk.location.screen) }
                    }
                }
                StatusLine()
            }
        }
        .ignoresSafeArea(.container, edges: desk.library != nil && desk.location.screen != .settings ? .top : [])
        .font(.system(size: interfaceSize))
        .background(Color.parchment)
        .background {
            GeometryReader { geometry in
                Color.clear.onChange(of: geometry.size, initial: true) { _, size in
                    if size.width > 0 && size.height > 0 && size != desk.viewport { desk.viewport = size }
                }
            }
        }
        .onAppear {
            let open = openWindow
            desk.reopenWindow = { open(id: "desk") }
        }
        .onChange(of: desk.arrangement) { _, _ in desk.saveArrangement() }
        .overlay {
            if let request = desk.additions.first {
                ZStack {
                    Color.black.opacity(0.16).ignoresSafeArea().onTapGesture { desk.decide(request, allow: false) }
                    PermissionCard(request: request).tableSurface(22).shadow(color: .black.opacity(0.16), radius: 18)
                }.id(request.id)
            }
        }
        .overlay { if desk.loading { ProgressView("Opening workspace…").tableSurface(22) } }
        .overlay {
            if dropTarget { RoundedRectangle(cornerRadius: 9).stroke(Color.jade, style: StrokeStyle(lineWidth: 2, dash: [7])).padding(6) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard desk.library != nil, !files.isEmpty else { return false }
            desk.panel = .importFiles(files)
            return true
        } isTargeted: { dropTarget = $0 }
        .popover(item: $desk.passagePrompt, attachmentAnchor: .point(.center)) { prompt in
            PassagePopover(prompt).environmentObject(desk).tint(.jade)
        }
        .sheet(item: $desk.panel) { panel in
            Modal(panel: panel).environmentObject(desk).tint(.jade).modifier(panel.dismissal)
        }
        .alert(item: $desk.notice) { notice in Alert(title: Text(mathLabel: notice.title), message: Text(notice.message)) }
    }
}

private struct Destination: View {
    @EnvironmentObject var desk: Desk
    var body: some View {
        switch desk.location.screen {
        case .home: Dashboard()
        case .collection(let kind): CollectionPage(collection: kind)
        case .item(let id):
            if let item = desk.state.current[id] { DocumentPage(item: item) }
            else { Empty("Waiting for this record", "Check the Review pane for missing files or different versions.", symbol: "tray") }
        case .map(let id): WorkspaceMap(root: id).id(desk.location.anchor?.mapKey ?? id?.uuidString ?? MapLayout.overview)
        case .discover: DiscoverPage()
        case .inbox: ReviewPage()
        case .calculator: CalculatorPage()
        case .settings: EmptyView()
        }
    }
}

struct DocumentPage: View {
    @EnvironmentObject var desk: Desk
    var item: Saved
    var body: some View {
        VStack(spacing: 0) {
            if item.keptBothVersions {
                HStack {
                    Label("Overlapping edits saved. Showing the Mac version.", systemImage: "arrow.triangle.branch")
                    Spacer()
                    Button("Compare versions") { desk.inspect = true; desk.inspector = .history }
                }.padding(9).font(.callout).background(Color.jade.opacity(0.10))
            }
            if let waiting = desk.state.waiting[item.id], !waiting.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "icloud.and.arrow.down")
                    Text("Newer files are arriving. You can keep editing this saved version.")
                        .lineLimit(2).help(waiting.joined(separator: "\n"))
                    Spacer()
                    Button("Inspect") { desk.visit(.inbox) }
                }.padding(8).font(.callout).background(Color.rust.opacity(0.10))
            }
            if item.record.archived {
                HStack {
                    Label("In the archive", systemImage: "archivebox")
                    Spacer()
                    Button("Restore") { desk.mutate(item.id) { $0.archived = false } }
                }.padding(10).background(Color.rust.opacity(0.1))
            }
            switch item.record.content {
            case .subject(let subject): SubjectPage(item: item, subject: desk.fields(item, \.subject, subject))
            case .goal(let goal): GoalPage(item: item, goal: desk.fields(item, \.goal, goal))
            case .source(let source): ReaderPage(item: item, source: desk.fields(item, \.source, source))
            case .note(let note): NotePage(item: item, note: desk.fields(item, \.note, note))
            case .project(let project): ProjectPage(item: item, project: desk.fields(item, \.project, project), session: desk.session(item.id))
            case .exercise(let exercise): ExercisePage(item: item, exercise: desk.fields(item, \.exercise, exercise))
            case .result(let result): ResultPage(item: item, result: result)
            case .conversation: AgentPane(expanded: true)
            case .annotation(let mark): AnnotationPage(item: item, mark: desk.fields(item, \.annotation, mark))
            case .proposal(let change): ProposalPage(item: item, proposal: change)
            case .relation(let relation): RelationPage(item: item, relation: desk.fields(item, \.relation, relation))
            }
        }
    }
}

struct Welcome: View {
    @EnvironmentObject var desk: Desk

    var body: some View {
        ZStack {
            GeometryNet().opacity(0.36).allowsHitTesting(false)
            HStack(alignment: .center, spacing: 48) {
                VStack(alignment: .leading, spacing: 17) {
                    Brand(size: 60)
                    Text("Formalith").serif(48, .medium).tracking(-1.5)
                    Text("Read, work out a proof, and write it up with your sources beside you.")
                        .font(.title3).lineSpacing(4).foregroundStyle(.secondary)
                    Button("Check tools and accounts…") { desk.visit(.settings) }.buttonStyle(.link)
                }.frame(width: 260, alignment: .leading)
                WorkspacePicker(list: desk.workspaces)
                    .frame(maxWidth: 520).padding(24)
                    .background(Color.parchment, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.rule))
            }.padding(30)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct GeometryNet: View {
    var body: some View {
        Canvas { pen, size in
            let center = CGPoint(x: size.width * 0.72, y: size.height * 0.5)
            for i in 0..<32 {
                let theta = Double(i) * .pi / 32
                let rect = CGRect(x: -size.width * 0.38, y: -size.height * 0.32, width: size.width * 0.76, height: size.height * 0.64)
                let transform = CGAffineTransform(translationX: center.x, y: center.y).rotated(by: theta)
                let path = Path(ellipseIn: rect).applying(transform)
                pen.stroke(path, with: .color(.jade.opacity(0.28)), lineWidth: 0.6)
            }
        }.mask(LinearGradient(colors: [.clear, .clear, .white], startPoint: .leading, endPoint: .trailing))
    }
}

private struct WorkspaceBar: View {
    @EnvironmentObject var desk: Desk
    private var scope: String {
        if let goal = desk.goal.flatMap({ desk.state.current[$0] }) { return goal.record.displayTitle }
        return desk.location.screen == .home ? "Dashboard" : StudyLabel.make(desk.title, limit: 28)
    }

    var body: some View {
        HStack(spacing: 4) {
            Glyph("Toggle navigator", "sidebar.left") { desk.sidebar.toggle() }
            if !desk.display.navigation {
                Glyph("Workspaces", "square.grid.2x2") { desk.showWorkspaces() }
            }
            Glyph("Go back", "chevron.left") { desk.back() }.disabled(desk.backStack.isEmpty)
            Glyph("Go forward", "chevron.right") { desk.forward() }.disabled(desk.forwardStack.isEmpty)
            Divider().frame(height: 15).padding(.horizontal, 7)
            Menu {
                Button("Dashboard · \(desk.title)") { desk.visit(.home) }
                Section("Work goals") {
                    ForEach(desk.state.records(.goal)) { item in Button(MathLabel.plain(item.title)) { desk.visit(.item(item.id)) } }
                    Button("New goal…") { desk.begin(.goal) }
                }
            } label: {
                Label(MathLabel.plain(scope), systemImage: desk.goal == nil ? "square.grid.2x2" : "scope")
                    .lineLimit(1).fontWeight(.medium)
            }.menuStyle(.borderlessButton).fixedSize().tint(Theme.ink)
                .help(desk.goal.map { desk.state.name($0) } ?? "Dashboard and goals in \(desk.title)")
            if desk.location.screen != .home && !desk.tabs.contains(desk.location.screen) &&
                (desk.goal != desk.location.screen.record || desk.goal == nil) {
                Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(.tertiary)
                Text(mathLabel: desk.selected?.record.displayTitle ?? desk.location.screen.title(desk.state))
                    .lineLimit(1).foregroundStyle(.secondary).help(desk.location.screen.title(desk.state))
            }
            Spacer(minLength: 6)
            if let item = desk.selected, !item.record.archived {
                ShortcutMenu(item: item)
            }
            if desk.selected != nil {
                Glyph("Attention map", "point.3.connected.trianglepath.dotted") { desk.visit(desk.attentionScreen) }
            }
            if desk.location.screen != .home {
                Glyph("Search workspace (⌘K)", "magnifyingglass") { desk.panel = .search("") }
                NewMenu()
            }
            Glyph("Commands (⇧⌘P)", "command") { desk.panel = .switcher(.commands) }
            Divider().frame(height: 16).padding(.horizontal, 6)
            if let item = desk.selected {
                Menu { ItemMenu(item: item) } label: { MenuGlyph("Document actions", "ellipsis.circle").frame(width: 25) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Document actions").accessibilityLabel("Document actions")
            }
            if desk.focusMode { Button("Exit focus") { desk.focusMode = false }.buttonStyle(.link) }
            ArrangementMenu()
            if !desk.starting, desk.selected?.kind != .conversation || desk.inspect { Glyph("Toggle inspector", "sidebar.right", active: desk.inspect) { desk.inspect.toggle() } }
        }
        .padding(.leading, desk.fullScreen ? 12 : 84).padding(.trailing, 12)
        .frame(height: desk.fullScreen ? 41 : 46)
        .background(Color.margin)
        .overlay(alignment: .bottom) { Color.rule.opacity(0.62).frame(height: 0.5) }
    }
}

struct NewMenu: View {
    @EnvironmentObject var desk: Desk
    var kinds = Kind.creatable
    var body: some View {
        Menu {
            ForEach(kinds, id: \.self) { kind in
                Button { desk.begin(kind) } label: { Label(kind.label, systemImage: kind.symbol) }
            }
            if kinds.contains(.manuscript) {
                Divider()
                Button("Import files…") { desk.chooseImport() }
                Button("Import from Overleaf or Git…") { desk.panel = .exchange(nil) }
            }
        } label: {
            MenuGlyph("New", "plus").font(.system(size: 14, weight: .medium)).frame(width: 25)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("New…").accessibilityLabel("New")
    }
}

private struct DocumentTabs: View {
    @EnvironmentObject var desk: Desk
    @State private var hover: Screen?

    private func name(_ screen: Screen) -> String {
        screen.record.flatMap { desk.state.current[$0]?.record.displayTitle } ?? screen.title(desk.state)
    }

    var body: some View {
        let names = Dictionary(grouping: desk.tabs, by: name)
        HStack(spacing: 6) {
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 3) {
                        ForEach(desk.tabs, id: \.self) { screen in
                            let title = name(screen)
                            let similar = names[title] ?? []
                            let suffix = similar.count > 1 ? " · \((similar.firstIndex(of: screen) ?? 0) + 1)" : ""
                            tab(screen, title: title + suffix).id(screen)
                        }
                    }.padding(.horizontal, 9)
                }.onChange(of: desk.location.screen, initial: true) { _, now in reader.scrollTo(now) }
            }
            if desk.tabs.count > 2 {
                Menu {
                    ForEach(desk.tabs, id: \.self) { screen in
                        Button {
                            desk.visit(screen)
                        } label: {
                            Label(MathLabel.plain(screen.title(desk.state)), systemImage: screen == desk.location.screen ? "checkmark" : screen.symbol(desk.state))
                        }
                    }
                } label: {
                    MenuGlyph("Open tabs", "chevron.down").frame(width: 24, height: 26)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().padding(.trailing, 8)
            }
        }.frame(height: 39).background(Color.margin)
    }

    private func tab(_ screen: Screen, title: String) -> some View {
        let active = desk.location.screen == screen
        let split = active && (desk.referencePane != nil || desk.sideDocument != nil)
        let fullTitle = screen.title(desk.state)
        return HStack(spacing: 3) {
            Button { desk.visit(screen) } label: {
                HStack(spacing: 7) {
                    Image(systemName: screen.symbol(desk.state)).foregroundStyle(active ? Theme.accent : Theme.secondary)
                    Text(mathLabel: title).lineLimit(1).truncationMode(.tail)
                    if split {
                        Image(systemName: "rectangle.split.2x1").foregroundStyle(Theme.accent)
                            .accessibilityLabel("Reading beside another document")
                    }
                }
                .frame(maxWidth: 235, minHeight: 29, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(fullTitle).accessibilityAddTraits(active ? .isSelected : [])
            Button { desk.close(screen) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .medium))
                    .frame(width: 19, height: 25).contentShape(Rectangle())
            }.foregroundStyle(Theme.secondary.opacity(active || hover == screen ? 1 : 0.55))
                .help("Close tab").accessibilityLabel("Close " + fullTitle)
        }.buttonStyle(.plain)
            .font(.system(size: 12, weight: active ? .medium : .regular))
            .foregroundStyle(active || hover == screen ? Theme.ink : Theme.secondary)
            .padding(.leading, 10).padding(.trailing, 5)
            .background(active ? Theme.control : hover == screen ? Theme.control.opacity(0.6) : .clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onHover { inside in
                if inside { hover = screen } else if hover == screen { hover = nil }
            }
            .help(fullTitle)
            .contextMenu {
                if let id = screen.record, desk.state.current[id]?.canPin == true {
                    if id == desk.layout.pinned { Button("Unpin") { desk.layout.pinned = nil } }
                    else { Button("Pin beside active document") { desk.pin(id) } }
                }
                Button("Close tab") { desk.close(screen) }
            }
    }
}

private struct StatusLine: View {
    @EnvironmentObject var desk: Desk
    var body: some View {
        HStack(spacing: 12) {
            if let issue = desk.saveError {
                Button { desk.visit(.inbox) } label: { Label("Unsaved · " + issue, systemImage: "exclamationmark.triangle").lineLimit(1) }
                    .buttonStyle(.plain).foregroundStyle(Color.rust)
            } else if !desk.status.isEmpty {
                Text(desk.status).lineLimit(1)
            } else {
                Label(desk.dirty.isEmpty ? "Saved locally" : "Editing…", systemImage: desk.dirty.isEmpty ? "checkmark" : "pencil")
                if let time = desk.lastSync {
                    Text("Checked folder \(time.formatted(date: .omitted, time: .standard))").foregroundStyle(.tertiary)
                }
            }
            Spacer()
            if let host = desk.nearbyHost { NearbyIndicator(host: host) }
            if !desk.jobs.isEmpty {
                ProgressView().controlSize(.mini)
                Button("\(desk.jobs.count) running") { desk.panel = .jobs }.buttonStyle(.link)
            }
            if let item = desk.selected {
                Text(item.kind.label)
                Button { desk.inspect = true; desk.inspector = .history } label: {
                    Label("History", systemImage: "clock.arrow.circlepath")
                }.buttonStyle(.plain).help("Version history")
            }
            if desk.state.reviewCount > 0 { Button("\(desk.state.reviewCount) to review") { desk.visit(.inbox) }.buttonStyle(.link) }
            Button { Task { await desk.refresh(true) } } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.plain).help("Check folder").accessibilityLabel("Check folder")
        }.font(.system(size: 11)).foregroundStyle(Theme.secondary).padding(.horizontal, 13)
            .frame(height: 25).background(Color.margin)
    }
}
