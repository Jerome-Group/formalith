import SwiftUI
import Engines

struct ProjectPage: View {
    @EnvironmentObject var desk: Desk
    let item: Saved
    @Binding var project: Project
    @Environment(\.documentSize) private var space
    @ObservedObject var session: ProjectSession
    @AppStorage("editor.font") var fontSize = TextSize.editor
    @AppStorage("editor.wrap") var wrap = true
    @AppStorage(StudyPreference.autoBuild.rawValue) var auto = true
    @AppStorage("editor.preview") var suggestions = false
    @State private var panel: EditorPanel?
    @State private var sourceShare = 0.5
    @GestureState private var dividerDrag = CGSize.zero
    @State private var pending: Execution?
    @State private var reviewCopy: Project?
    @State private var copies: [WorkingCopy.Summary] = []
    @State private var scan = 0
    @State private var scanIssue: String?
    @State private var manuscriptAction = false
    @State private var trustedSuggestions = false

    private var path: String { session.path.isEmpty ? project.root : session.path }
    private var file: FileValue? { project.files[path] }
    private var manuscript: Bool { project.language == .manuscript }
    private var proof: Bool { project.language == .lean }
    private var notebook: Bool { project.language == .notebook }
    private var latest: (Saved, ResultRecord)? { desk.state.results(for: item.id).first }
    private var text: Binding<String> {
        let selected = path
        return Binding(get: { project.files[selected]?.text ?? "" }, set: { value in
            guard project.files[selected]?.text != nil else { return }
            session.typing(in: project, path: selected, text: value)
            project.files[selected] = .text(value)
        })
    }
    private var resultName: String { manuscript ? "Build" : proof ? "Check" : "Run" }
    private var runModes: [ProjectSession.ViewMode] { manuscript ? [.source, .split, .preview] : [.source, .notebook] }

    enum EditorPanel: String, Identifiable {
        case files, comments, references, incoming, compare, experiment, supplied
        var id: String { rawValue }
    }
    enum Execution: Identifiable {
        case run(Int?, String?), inspect, live
        var id: String { String(describing: self) }
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            UsageLine(scope: item.id, title: "Project").padding(.horizontal, 12)
            Divider()
            let pendingCopies = copies.filter { ($0.changes ?? 0) > 0 }
            if !pendingCopies.isEmpty || scanIssue != nil {
                HStack {
                    let status = pendingCopies.count == 1 ? "External edits available" : "\(pendingCopies.count) working copies changed"
                    Label(scanIssue ?? status, systemImage: "square.and.pencil").lineLimit(2)
                    Spacer()
                    Button("Compare copies…") { panel = .incoming }
                    Glyph("Check copies", "arrow.clockwise") { scan += 1 }
                }.font(.callout).padding(.horizontal, 12).padding(.vertical, 5).background(Color.chalk)
            }
            VSplitView {
                main.frame(minHeight: 180)
                if session.footer {
                    Console(item: item, session: session, repair: repair)
                        .frame(minHeight: 105, idealHeight: min(250, space.height * 0.26),
                               maxHeight: manuscript ? min(390, max(145, space.height * 0.38)) : .infinity)
                }
            }
            Divider()
            ProjectStatus(item: item, session: session, cursor: session.cursor)
        }
        .task(id: scan) { await inspectCopies() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in scan += 1 }
        .sheet(item: $panel, onDismiss: { scan += 1 }) { current in
            Group {
                switch current {
                case .files: FilePanel(item: item, project: $project, session: session)
                case .references: CitationPanel(item: item, project: $project, session: session)
                case .comments: RemarksPanel(item: item, project: $project, session: session)
                case .incoming: ReturnPanel(item: item, copies: copies)
                case .compare: TargetPanel(item: item, project: project)
                case .experiment: ExperimentPanel(project: $project)
                case .supplied: SuppliedRunPanel(project: project)
                }
            }.modifier(SheetDismissal(current == .references ? .none : .editing))
        }
        .sheet(item: $pending) { choice in
            ExecutionConsent(project: reviewCopy ?? project) {
                pending = nil
                guard let reviewCopy, project == reviewCopy else {
                    desk.tell("Project changed. Review the current version first.")
                    return
                }
                session.trust(reviewCopy)
                execute(choice)
            }.modifier(SheetDismissal())
        }
        .onAppear {
            session.invalidateIfNeeded(project)
            session.setup(item, anchor: desk.location.anchor)
            if manuscript && latest == nil && session.job == nil && desk.sideDocument != nil {
                session.showing = .source
            }
            if session.job == nil, let latest {
                session.footer = manuscript || notebook ? latest.1.state != .completed : true
            }
        }
        .onChange(of: auto, initial: true) { _, enabled in
            if manuscript { session.queueBuild(item.id, desk: desk, enabled: enabled) }
        }
        .onChange(of: item.revision) { _, _ in
            if manuscript { session.queueBuild(item.id, desk: desk, enabled: auto) }
        }
        .onChange(of: desk.location.anchor) { _, next in session.setup(item, anchor: next) }
        .onChange(of: session.path) { _, _ in session.cursor.assistance.dismiss(); session.cancelInspection(); session.insight = nil }
        .onChange(of: project.files) { before, after in
            session.invalidateIfNeeded(project)
            if after[path] == nil { session.path = project.root }
            if manuscript && before != after { session.queueBuild(item.id, desk: desk, enabled: auto) }
            if proof && before != after { session.insight = nil }
            if proof && session.live { session.inspect(item, wait: true) }
        }
        .onChange(of: trustedSuggestions) { _, active in if !active { session.cursor.assistance.dismiss() } }
        .onDisappear { session.pause() }
    }

    private var toolbar: some View {
        HStack(spacing: 4) {
            Glyph("Project files", "folder") { panel = .files }.reviewControl("project-files")
            let filename = Text(path).lineLimit(1).truncationMode(.middle).font(.callout.monospaced())
            Group {
                if project.files.count == 1 {
                    filename
                } else {
                    Menu {
                        ForEach(project.files.keys.sorted(), id: \.self) { name in
                            Button { session.showFile(name) } label: {
                                if name == path && session.showing != .preview {
                                    Label(name, systemImage: "checkmark")
                                } else { Text(name) }
                            }
                        }
                    } label: { filename }.menuStyle(.borderlessButton).help("Open project file")
                }
            }.frame(minWidth: 65, idealWidth: 140, maxWidth: 245, alignment: .leading)
            if manuscript || notebook {
                Group {
                    if space.width < 575 { modePicker.pickerStyle(.menu).frame(width: 92) }
                    else { modePicker.pickerStyle(.segmented).fixedSize() }
                }
                    .onChange(of: session.showing) { _, mode in if mode == .notebook { session.path = project.root } }
            }
            Spacer(minLength: 0)
            if manuscript {
                Glyph("References", "books.vertical") { panel = .references }
                Glyph("Show PDF", "arrow.right.doc.on.clipboard") { forward() }.disabled(!canSync)
            }
            if project.suppliedRun != nil { Glyph("Inspect run", "shippingbox") { panel = .supplied } }
            if [.script, .sage].contains(project.language) {
                Glyph("Experiment inputs", "slider.horizontal.3") { panel = .experiment }
            }
            if proof { Glyph("Inspect goal", "scope", active: session.live) { execute(.inspect) } }
            Menu {
                Button("Ask about selection") { ask() }
                if !notebook {
                    Button("Suggest insertion · ⌥⌘Return") {
                        session.cursor.assistance.request(item.id, desk: desk, cursor: session.cursor, file: path)
                    }
                }
                if suggestions {
                    Toggle("Automatic suggestions for this document", isOn: $trustedSuggestions)
                }
                if !notebook { Button("Complete word") { session.cursor.text?.complete(nil) } }
                Divider()
                Button("Comments (\(project.remarks.filter { !$0.resolved }.count))") { panel = .comments }
                if manuscript {
                    Button("Fix build") { session.repair(item.id, desk: desk) }.disabled(session.job != nil)
                    Button("Discuss build failure…") { askForRepair() }.disabled(latest?.1.diagnostics.isEmpty != false)
                }
                if proof {
                    Button(session.live ? "Pause live goals" : "Enable live goals") {
                        if session.live { session.live = false; session.cancelInspection() }
                        else { execute(.live) }
                    }
                }
                Divider()
                Button("Create an external copy…") { checkout() }
                Button("Compare returned copy…") { panel = .incoming }
                if manuscript {
                    Button("Overleaf and Git…") { desk.panel = .exchange(item) }
                }
                Button("Export…") { desk.panel = .export(item) }
            } label: { MenuGlyph("Project actions", "ellipsis.circle").frame(width: 20) }
                .menuStyle(.borderlessButton).fixedSize().menuIndicator(.hidden)
                .accessibilityLabel("Project actions")
            if manuscript {
                Toggle("Auto", isOn: $auto)
                    .toggleStyle(.button).tint(Color.jade).controlSize(.small).fixedSize()
                    .accessibilityLabel("Auto-compile LaTeX")
                    .help("Automatically build the active manuscript on opening and after a pause in editing")
            }
            if let job = session.job {
                ProgressView().controlSize(.small)
                Glyph("Cancel \(resultName)", "stop.fill") { desk.jobs.first(where: { $0.id == job })?.cancel() }
            } else {
                Button { execute(.run(nil, nil)) } label: {
                    Label(resultName, systemImage: proof ? "checkmark" : "play.fill")
                }.buttonStyle(.borderedProminent).controlSize(.small).help("Run entry file · ⌘Return")
            }
        }.padding(.horizontal, 8).frame(height: 39).background(Color.margin.opacity(0.55))
    }

    private var modePicker: some View {
        Picker("Layout", selection: $session.showing) {
            ForEach(runModes, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
        }.labelsHidden()
    }

    @ViewBuilder private var main: some View {
        if notebook && session.showing == .notebook {
            NotebookPage(value: text, record: item.id, path: path, automatic: suggestions && trustedSuggestions,
                         run: latest?.1.input?.revision == item.revision && !desk.dirty.contains(item.id) ? latest?.1 : nil,
                         working: session.job != nil, execute: { cell, kernel in execute(.run(cell, kernel)) })
        } else if manuscript && session.showing == .split {
            GeometryReader { area in
                let stacked = area.size.width < 746 && area.size.height > 475
                let layout = stacked ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
                let extent = max(1, (stacked ? area.size.height : area.size.width) - 6)
                let minimum = min(extent / 2, stacked ? 170 : 232)
                let change = stacked ? dividerDrag.height : dividerDrag.width
                let length = min(extent - minimum, max(minimum, extent * sourceShare + change))
                layout {
                    source.frame(width: stacked ? nil : length, height: stacked ? length : nil).clipped()
                    Color.margin
                        .frame(width: stacked ? nil : 6, height: stacked ? 6 : nil)
                        .overlay {
                            Capsule().fill(Color.secondary.opacity(0.4)).frame(width: stacked ? 28 : 2, height: stacked ? 2 : 28)
                        }
                        .contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .updating($dividerDrag) { value, state, _ in state = value.translation }
                            .onEnded { value in
                                let delta = stacked ? value.translation.height : value.translation.width
                                sourceShare = max(minimum / extent, min(1 - minimum / extent, sourceShare + delta / extent))
                            })
                        .onTapGesture(count: 2) { sourceShare = 0.5 }
                        .accessibilityLabel("Source and PDF divider")
                        .accessibilityAdjustableAction { direction in
                            sourceShare = min(0.8, max(0.2, sourceShare + (direction == .increment ? 0.05 : -0.05)))
                        }
                    preview.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                }
            }
        } else if manuscript && session.showing == .preview { preview }
        else { source }
    }

    private var source: some View {
        VStack(spacing: 0) {
            if let basis = project.basis {
                HStack {
                    ReferenceButton(ref: basis)
                    Spacer()
                    if proof {
                        Button("Compare statement…") { desk.attempt { try desk.flush(); panel = .compare } }
                    }
                }.padding(.horizontal, 8).padding(.top, 6)
            }
            if proof {
                HStack {
                    Text("Theorem").subhead()
                    TextField("Qualified declaration name", text: $project.declaration).textFieldStyle(.roundedBorder)
                    Toggle("Live", isOn: Binding(get: { session.live }, set: { enabled in
                        if enabled { execute(.live) } else { session.live = false; session.cancelInspection() }
                    }))
                }.padding(.horizontal, 8).padding(.top, 8)
                HStack {
                    Text("Target").subhead()
                    TextField("Optional type, e.g. ∀ x : ℝ, x + 0 = x", text: Binding(
                        get: { project.proofTarget ?? "" }, set: { project.proofTarget = $0.isEmpty ? nil : $0 }
                    ), axis: .vertical).lineLimit(1...4).textFieldStyle(.roundedBorder)
                    Image(systemName: "info.circle").help("Lean compares the whole theorem type against this closed proposition. Use qualified names and explicit binders.")
                }.padding(.horizontal, 8).padding(.bottom, 8)
            }
            if file?.text != nil {
                if manuscript, path == "sections/abstract.tex", file?.text?.isEmpty == true {
                    Button("Insert abstract environment") {
                        text.wrappedValue = "\\begin{abstract}\n\n\\end{abstract}\n"
                        session.jump(path, line: 2)
                    }.padding(8)
                }
                EditorSurface(value: text, cursor: session.cursor, positionKey: path, language: (path as NSString).pathExtension.lowercased(),
                              wrap: wrap, fontSize: fontSize, completions: project.completionNames, errors: errors,
                              onTyping: {
                                  if suggestions && trustedSuggestions {
                                      session.cursor.assistance.request(item.id, desk: desk, cursor: session.cursor, file: path, automatic: true)
                                  }
                              }, onSuggest: {
                                  session.cursor.assistance.suggestOrInsert(item.id, desk: desk, cursor: session.cursor, file: path)
                              }, onRun: { execute(.run(nil, nil)) }, passageAction: {
                                  desk.editorAction(item: item, file: path, intent: $0, selection: $1, line: $2, contents: $3)
                              }).id(path)
                    .background(Color(nsColor: .textBackgroundColor))
            } else if case .asset(let hash) = file {
                if path.lowercased().hasSuffix(".pdf"), let lib = desk.library {
                    ReadOnlyPDF(library: lib, digest: hash)
                } else {
                    ImageArtifact(name: path, digest: hash).padding()
                    Spacer()
                }
            }
            InsertionBar(session.cursor)
        }
    }

    private var errors: Set<Int> {
        let diagnostics = session.insight?.diagnostics ?? (session.version == item.revision ? session.latest?.diagnostics : nil) ?? []
        return Set(diagnostics.compactMap { info in
            guard let loc = info.location, loc.path == path, info.severity == .error else { return nil }
            return loc.line
        })
    }
    private var preview: some View {
        ManuscriptPreview(item: item, session: session, reader: session.reader)
    }
    private var mappedResult: ResultRecord? {
        BuildPreview(desk.state.results(for: item.id)).visible(preferPartial: session.partial)
    }
    private var canSync: Bool {
        guard !desk.dirty.contains(item.id), let run = mappedResult else { return false }
        return run.input?.revision == item.revision && run.mappedPDF != nil
    }

    private func execute(_ request: Execution) {
        if !manuscript && !session.permits(project) { reviewCopy = project; pending = request; return }
        switch request {
        case .run(let cell, let kernel): session.run(item.id, desk: desk, through: cell, kernel: kernel)
        case .inspect: session.inspect(item, wait: false)
        case .live: session.live = true; session.inspect(item, wait: false)
        }
    }
    private func ask() {
        desk.attempt {
            try desk.flush()
            let saved = try desk.store().get(item.id)
            let ref = saved.reference(file: path, line: session.cursor.line, quote: session.cursor.selection)
            desk.clip = ref
            desk.askAbout(ref)
        }
    }
    private func askForRepair() {
        guard let latest else { return }
        ask()
        desk.extraContext.insert(latest.0.id)
        desk.composer = "Fix the build failure with the smallest source edit. Keep the mathematics and target unchanged. Rebuild once and report what remains.\n" + latest.1.diagnostics.clipped(2800)
        desk.mode = .edit
    }

    private func forward() {
        guard canSync, let result = mappedResult else { return }
        let input = item
        let file = path, line = session.cursor.line, column = session.cursor.column
        let revision = item.revision
        if session.showing == .source { session.showing = .split }
        desk.perform("Sync to PDF") { lib in
            let build = try await Task.detached { try result.navigation(input, library: lib) }.value
            guard let point = try await Device.engines.texToPDF(build: build, path: file, line: line, column: column) else {
                throw Problem.message("This line has no matching PDF location.")
            }
            guard desk.state.current[item.id]?.revision == revision, !desk.dirty.contains(item.id) else { return }
            session.reader.point(point.page, x: point.x, y: point.y)
        }
    }

    private func repair(_ edit: TeXRepair.LineEdit) {
        desk.attempt {
            try desk.flush()
            let file = edit.location.path
            guard var latest = try desk.store().get(item.id).record.content.project, let old = latest.files[file]?.text,
                  session.version == desk.state.current[item.id]?.revision else {
                throw Problem.message("The manuscript changed. Rebuild to refresh the suggested repair.")
            }
            var lines = old.components(separatedBy: "\n")
            let index = edit.location.line - 1
            guard lines.indices.contains(index), lines[index] == edit.original else { throw Problem.message("The source line changed.") }
            lines[index] = edit.replacement
            latest.files[file] = .text(lines.joined(separator: "\n"))
            project = latest
            session.jump(file, line: index + 1)
            session.run(item.id, desk: desk)
        }
    }

    private func inspectCopies() async {
        guard let library = desk.library else { return }
        do {
            let original = item
            let result = try await Task.detached(priority: .utility) {
                try WorkingCopy.inspect(original, in: library)
            }.value
            try Task.checkCancellation()
            copies = result
            scanIssue = result.compactMap(\.issue).first
        } catch is CancellationError {} catch { if !Task.isCancelled { scanIssue = error.localizedDescription } }
    }

    private func checkout() {
        let file = path
        desk.perform("Open external copy", record: item.id) { lib in
            let captured = try lib.get(item.id)
            let copy = try await Task.detached { try WorkingCopy.create(captured, in: lib) }.value
            scan += 1
            NSWorkspace.shared.activateFileViewerSelecting([copy.folder.appendingPathComponent(file)])
        }
    }
}

private struct ExecutionConsent: View {
    let project: Project
    var allow: () -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetTop("Run \(project.language.rawValue) on this Mac?")
            Text("The selected project and its dependencies can access files and the network with your Mac account permissions. Only run code you trust.")
            Text("\(project.root) · \(project.files.count) files").font(.callout.monospaced())
            Text("Trust continues as you type. Closing the document or changing its files elsewhere requires a new review.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Trust and run") { allow() }.buttonStyle(.borderedProminent)
            }
        }.sheetSurface()
    }
}

private struct ProjectStatus: View {
    @EnvironmentObject var desk: Desk
    var item: Saved
    @ObservedObject var session: ProjectSession
    @ObservedObject var cursor: EditorCursor
    var body: some View {
        HStack(spacing: 8) {
            if session.showing != .preview && session.showing != .notebook {
                Text("Ln \(cursor.line)   Col \(cursor.column)").font(.caption.monospacedDigit())
                if !cursor.selection.isEmpty {
                    Button("Ask") {
                        desk.attempt {
                            try desk.flush()
                            let saved = try desk.store().get(item.id)
                            desk.askAbout(saved.reference(file: session.path, line: cursor.line, quote: cursor.selection))
                        }
                    }.buttonStyle(.link)
                }
            }
            if session.inspecting { ProgressView().controlSize(.mini) }
            Spacer()
            if session.buildScheduled && session.job == nil {
                Label("Build queued", systemImage: "clock").font(.caption).foregroundStyle(.secondary)
            } else if let input = desk.state.results(for: item.id).first?.1 {
                let stale = input.input?.revision != item.revision || desk.dirty.contains(item.id)
                Badge(stale ? "Earlier result" : input.state.rawValue.capitalized, stale ? .secondary : input.colour)
            }
            Button { session.footer.toggle() } label: { Label("Output", systemImage: "rectangle.bottomthird.inset.filled") }
                .buttonStyle(.plain)
        }.padding(.horizontal, 11).frame(height: 28).background(Color.margin)
            .onChange(of: cursor.location) { _, _ in
                if session.live { session.inspect(item, wait: true) }
            }
    }
}
