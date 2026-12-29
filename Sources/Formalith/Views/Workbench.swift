import SwiftUI

struct Workbench: View {
    @EnvironmentObject private var desk: Desk
    @Environment(\.openWindow) private var openWindow
    @AppStorage("interface.font") private var interfaceSize = TextSize.interface
    @State private var dropTarget = false

    var body: some View {
        VStack(spacing: 0) {
            if desk.library == nil || desk.showWelcome {
                if desk.location.screen == .settings { Preferences() } else { Welcome() }
            } else {
                WorkspaceBar()
                Divider()
                WorkspaceColumns {
                    VStack(spacing: 0) {
                        if !desk.tabs.isEmpty { DocumentTabs(); Divider() }
                        ReadingPanes { Destination().id(desk.location.screen) }
                    }
                }
                Divider()
                StatusLine()
            }
        }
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
                    Color.black.opacity(0.16).ignoresSafeArea()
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
        .sheet(item: $desk.panel) { panel in Modal(panel: panel).environmentObject(desk).tint(.jade) }
        .alert(item: $desk.notice) { notice in Alert(title: Text(notice.title), message: Text(notice.message)) }
    }
}

private struct Destination: View {
    @EnvironmentObject var desk: Desk
    var body: some View {
        switch desk.location.screen {
        case .home:
            if desk.starting { AgentPane(expanded: true, starting: true) }
            else { Dashboard() }
        case .collection(let kind): CollectionPage(collection: kind)
        case .item(let id):
            if let item = desk.state.current[id] { DocumentPage(item: item) }
            else { Empty("Waiting for this record", "Check the Review pane for missing files or different versions.", symbol: "tray") }
        case .map(let id): AttentionMap(root: id).id(desk.location.anchor?.mapKey ?? id?.uuidString ?? MapLayout.overview)
        case .discover: DiscoverPage()
        case .inbox: ReviewPage()
        case .calculator: CalculatorPage()
        case .settings: Preferences()
        }
    }
}

struct DocumentPage: View {
    @EnvironmentObject var desk: Desk
    var item: Saved
    var body: some View {
        VStack(spacing: 0) {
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

struct Brand: View {
    var size: CGFloat
    var body: some View {
        Canvas { context, bounds in
            context.scaleBy(x: bounds.width / 100, y: bounds.height / 100)
            func draw(_ points: [(CGFloat, CGFloat)], _ color: Color) {
                var path = Path()
                path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
                path.closeSubpath()
                context.fill(path, with: .color(color))
            }
            draw([(12,25),(51,3),(90,25),(51,47)], .jade)
            draw([(12,33),(47,53),(47,97),(12,75)], .ink)
            draw([(55,53),(90,33),(90,50),(55,70)], .jade)
            draw([(55,78),(73,68),(73,83),(55,94)], .rust)
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct Welcome: View {
    @EnvironmentObject var desk: Desk
    private var recents: [String] { UserDefaults.standard.stringArray(forKey: "recentFolders") ?? [] }

    var body: some View {
        ZStack {
            GeometryNet().opacity(0.36).allowsHitTesting(false)
            HStack(alignment: .center, spacing: 75) {
                VStack(alignment: .leading, spacing: 17) {
                    Brand(size: 70)
                    Text("Formalith").serif(53, .medium).tracking(-1.7)
                    Text("Read, work out a proof, and write it up\nwith your sources beside you.").font(.title3).lineSpacing(5).foregroundStyle(.secondary)
                    HStack {
                        Button("Create Workspace…") { desk.choose(create: true) }.buttonStyle(.borderedProminent)
                        Button("Open Folder…") { desk.choose(create: false) }
                    }.controlSize(.large).padding(.top, 9)
                    if desk.library != nil { Button("Return to \(desk.title)") { desk.showWelcome = false }.buttonStyle(.link) }
                }
                VStack(alignment: .leading, spacing: 14) {
                    if !recents.isEmpty && !CommandLine.arguments.contains("--gui") {
                        SectionTitle("Recent workspaces")
                        ForEach(recents.prefix(5), id: \.self) { path in
                            Button { desk.open(URL(fileURLWithPath: path)) } label: {
                                Label((path as NSString).lastPathComponent, systemImage: "folder").frame(maxWidth: .infinity, alignment: .leading)
                            }.buttonStyle(.plain).help(path)
                        }
                        Divider()
                    }
                    Label("Store your work", systemImage: "externaldrive").fontWeight(.semibold)
                    Text("Choose a new, empty folder. For access across your Macs, use Google Drive for desktop and make the whole folder available offline.")
                    Divider()
                    Label("Work with an agent", systemImage: "bubble.left.and.text.bubble.right").fontWeight(.semibold)
                    Text("Sign in to Codex once on this Mac. You choose when to send a question and which passages to include.")
                    Button("Check tools and accounts…") { desk.visit(.settings) }.buttonStyle(.link)
                }.foregroundStyle(.secondary).lineSpacing(4).frame(width: 270).tableSurface(23)
            }.padding(40)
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

    var body: some View {
        HStack(spacing: 4) {
            Glyph("Toggle navigator", "sidebar.left", active: desk.sidebar) { desk.sidebar.toggle() }
            Glyph("Go back", "chevron.left") { desk.back() }.disabled(desk.backStack.isEmpty)
            Glyph("Go forward", "chevron.right") { desk.forward() }.disabled(desk.forwardStack.isEmpty)
            Divider().frame(height: 16).padding(.horizontal, 6)
            Menu {
                Button("All work") { desk.visit(.home) }
                ForEach(desk.state.records(.goal)) { item in Button(item.title) { desk.visit(.item(item.id)) } }
            } label: {
                Label(desk.state.name(desk.goal), systemImage: "scope").lineLimit(1).fontWeight(.medium)
            }.menuStyle(.borderlessButton).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 225, alignment: .leading)
            if desk.goal != desk.location.screen.record || desk.goal == nil {
                Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(.tertiary)
                Text(desk.location.screen.title(desk.state)).lineLimit(1).foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            if let item = desk.selected, !item.record.archived {
                ShortcutMenu(item: item)
            }
            if desk.selected != nil {
                Glyph("Attention map", "point.3.connected.trianglepath.dotted") { desk.visit(desk.attentionScreen) }
            }
            Glyph("Commands", "command") { desk.panel = .switcher(.commands) }
            Glyph("Search", "magnifyingglass") { desk.panel = .search }
            Glyph("Import files", "square.and.arrow.down") { desk.chooseImport() }
            NewMenu()
            Divider().frame(height: 16).padding(.horizontal, 6)
            if let item = desk.selected {
                Menu { ItemMenu(item: item) } label: { MenuGlyph("Document actions", "ellipsis.circle").frame(width: 25) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Document actions").accessibilityLabel("Document actions")
            }
            if desk.focusMode { Button("Exit focus") { desk.focusMode = false }.buttonStyle(.link) }
            ArrangementMenu()
            if !desk.starting, desk.selected?.kind != .conversation || desk.inspect { Glyph("Toggle inspector", "sidebar.right", active: desk.inspect) { desk.inspect.toggle() } }
        }.padding(.horizontal, 12).frame(height: 37).background(Color.margin)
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
                Button("Import from Overleaf or Git…") { desk.panel = .exchange(nil) }
            }
        } label: {
            MenuGlyph("New", "plus").font(.system(size: 14, weight: .medium)).frame(width: 25)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("New…").accessibilityLabel("New")
    }
}

private struct DocumentTabs: View {
    @EnvironmentObject var desk: Desk
    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(desk.tabs, id: \.self) { screen in
                        let active = desk.location.screen == screen
                        HStack(spacing: 5) {
                            Button { desk.visit(screen) } label: {
                                Label(screen.title(desk.state), systemImage: screen.symbol(desk.state)).lineLimit(1)
                            }.buttonStyle(.plain)
                            Button { desk.close(screen) } label: {
                                Image(systemName: "xmark").font(.system(size: 8, weight: .semibold)).frame(width: 15, height: 18)
                            }.buttonStyle(.plain).foregroundStyle(.secondary).help("Close document").accessibilityLabel("Close document")
                        }.font(.system(size: 12, weight: active ? .medium : .regular))
                            .padding(.horizontal, 10).frame(maxWidth: desk.viewport.width >= 1536 ? 295 : 225).frame(height: 33)
                            .help(screen.title(desk.state))
                            .foregroundStyle(active ? Color.ink : .secondary)
                            .background(active ? Color.parchment : .clear)
                            .overlay(alignment: .bottom) { if active { Color.jade.frame(height: 2) } }
                            .overlay(alignment: .trailing) { Color.rule.frame(width: 1) }
                            .contextMenu {
                                if let id = screen.record, desk.state.current[id]?.canPin == true {
                                    if id == desk.layout.pinned { Button("Unpin") { desk.layout.pinned = nil } }
                                    else { Button("Pin beside active document") { desk.pin(id) } }
                                }
                                Button("Close") { desk.close(screen) }
                            }
                            .id(screen)
                    }
                }
            }.frame(height: 33).background(Color.margin)
                .onChange(of: desk.location.screen, initial: true) { _, now in reader.scrollTo(now) }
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
        }.font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 13).frame(height: 26).background(Color.margin)
    }
}
