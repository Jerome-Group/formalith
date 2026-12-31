import SwiftUI

extension Desk {
    func chooseImport() {
        let pick = NSOpenPanel()
        pick.canChooseDirectories = true
        pick.canChooseFiles = true
        pick.allowsMultipleSelection = true
        pick.prompt = "Import"
        pick.message = "Choose papers, books, lecture notes, bibliographies, scripts, notebooks or a project folder or ZIP."
        guard pick.runModal() == .OK else { return }
        panel = .importFiles(pick.urls)
    }

    func importFiles(_ urls: [URL], goal: UUID?, type: Source.Kind?, keepDuplicates: Bool) {
        panel = nil
        perform("Import material") { [self] library in
            var incoming: [Saved] = []
            var errors: [String] = []
            for url in urls {
                do {
                    let records = try await Task.detached(priority: .userInitiated) {
                        try Transfer(library: library).intake(url, goal: goal, kind: type)
                    }.value
                    for record in records {
                        try Task.checkCancellation()
                        let item = try fileMaterial(record, keepDuplicates: keepDuplicates)
                        incoming.append(item)
                    }
                } catch is CancellationError { break }
                catch { errors.append("\(url.lastPathComponent) · \(error.localizedDescription)") }
            }
            if incoming.count == 1, let item = incoming.first { visit(.item(item.id), goal: goal) }
            else if !incoming.isEmpty { visit(.collection(.library), goal: goal) }
            if !errors.isEmpty { report(Problem.message(errors.joined(separator: "\n")), title: "Some items need attention") }
            tell("Filed \(incoming.count) items")
        }
    }

    func fileMaterial(_ record: Record, keepDuplicates: Bool = false) throws -> Saved {
        if !keepDuplicates, let source = record.content.source,
           var existing = state.records(.source).first(where: { item in
               guard let current = item.record.content.source else { return false }
               if let digest = source.original { return current.original == digest }
               guard let doi = source.doi.nonempty else { return false }
               return doi.caseInsensitiveCompare(current.doi) == .orderedSame
           }) {
            let additions = record.goals.filter { !existing.record.goals.contains($0) }
            if !additions.isEmpty {
                existing.record.goals.append(contentsOf: additions)
                existing = try store().save(existing.record, base: existing.revision)
                accept(existing)
            }
            return existing
        }
        return try add(record, author: "Import", navigate: false)
    }
}

struct IntakePanel: View {
    @EnvironmentObject var desk: Desk
    let urls: [URL]
    @State private var goal: UUID?
    @State private var type: Source.Kind?
    @State private var duplicate = false
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            SheetTop("Import into \(desk.title)")
            ScrollView {
                VStack(alignment: .leading) {
                    ForEach(urls, id: \.self) { url in Label(url.lastPathComponent, systemImage: url.hasDirectoryPath ? "folder" : "doc").lineLimit(1) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: min(140, CGFloat(urls.count) * 25)).tableSurface(9)
            RecordPicker(label: "File under", entries: desk.state.records(.goal), selection: $goal, none: "Workspace only")
            Picker("Treat as", selection: $type) {
                Text("Detect source or project").tag(Source.Kind?.none)
                ForEach(Source.Kind.allCases, id: \.self) { kind in Text(kind.rawValue).tag(Optional(kind)) }
            }.disabled(urls.contains { $0.hasDirectoryPath })
            Toggle("Keep duplicate sources as separate editions", isOn: $duplicate)
            Text("Formalith copies the files into this workspace. BibTeX and RIS entries become references. Project folders include all visible files. Nothing here executes during import.")
                .font(.callout).foregroundStyle(.secondary).lineSpacing(3)
            HStack {
                Spacer()
                Button("Import") { desk.importFiles(urls, goal: goal, type: type, keepDuplicates: duplicate) }.keyboardShortcut(.defaultAction)
            }
        }.sheetSurface().onAppear { goal = desk.goal }
    }
}

struct ExportPanel: View {
    @EnvironmentObject var desk: Desk
    var item: Saved
    @State private var mode = ExportMode.original
    @State private var reveal = true
    @State private var choices: [String] = []
    @State private var included: Set<String> = []
    @State private var entry = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            SheetTop("Export \(item.title)")
            Picker("Format", selection: $mode) {
                ForEach(ExportMode.available(for: item)) { mode in Text(mode.label(item)).tag(mode) }
            }.pickerStyle(.radioGroup)
            if mode == .json {
                Text("Includes private record metadata and references. File attachments stay in the workspace.").foregroundStyle(Color.rust)
            } else if mode == .bundle {
                Text("Exports the saved run, its output, environment and the inputs you select. Check scripts and results for private data. An incomplete bundle may need more files before rerunning.").font(.callout)
                ScrollView {
                    VStack(alignment: .leading) {
                        ForEach(choices, id: \.self) { name in
                            Toggle(name, isOn: Binding(get: { included.contains(name) }, set: { keep in
                                if keep { included.insert(name) } else { included.remove(name) }
                            })).disabled(entry == name)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 160)
                .task {
                    do {
                        let project = try Transfer(library: desk.store()).runProject(item)
                        entry = project.root
                        choices = project.files.keys.sorted()
                        included = Set(choices)
                    } catch { desk.report(error) }
                }
            } else if mode == .overleaf {
                Text("Upload this ZIP as a project in Overleaf. To bring changes back, choose Compare returned copy in your manuscript.")
            } else if mode == .reviewPDF {
                Text("Includes open comments. Matching quoted text anchors comments when possible. Other comments are in the margin.")
            } else if item.kind == .manuscript {
                Text("Includes project content only. Chat, agent requests and internal review comments stay in the workspace. Check the source files for any personal material.")
            }
            Toggle("Reveal in Finder", isOn: $reveal)
            HStack {
                Spacer()
                Button("Choose destination…") { export() }.disabled(mode == .bundle && entry.isEmpty).keyboardShortcut(.defaultAction)
            }
        }.sheetSurface()
    }

    private func export() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export here"
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        desk.panel = nil
        let format = mode, show = reveal, inputs = included
        desk.perform("Export \(item.title)") { library in
            let latest = try format == .bundle ? library.dereference(item.ref) : library.get(item.id)
            let name = Transfer.filename(item.title) + " " + latest.revision.shortDigest
            var target = folder.appendingPathComponent(name, isDirectory: true)
            var index = 2
            while FileManager.default.fileExists(atPath: target.path) {
                target = folder.appendingPathComponent(name + " \(index)", isDirectory: true)
                index += 1
            }
            let location = target
            let paths = try await Task.detached {
                try Transfer(library: library).export(latest, to: location, mode: format, inputs: inputs)
            }.value
            desk.tell("Exported \(paths.count) files")
            if show { NSWorkspace.shared.activateFileViewerSelecting(paths.map { location.appendingPathComponent($0) }) }
        }
    }
}

struct DiscoverPage: View {
    @EnvironmentObject var desk: Desk
    @State private var query = ""
    @State private var provider = Catalog.Provider.crossref
    @State private var results: [Record] = []
    @State private var selected: UUID?
    @State private var run: UUID?
    @State private var progress = ""
    @State private var saved: [UUID: UUID] = [:]

    var body: some View {
        PaperScroll {
            Text("Find literature").serif(28)
            HStack {
                TextField("Title, author, DOI or phrase", text: $query).field().onSubmit { search() }
                Picker("Catalogue", selection: $provider) {
                    ForEach(Catalog.Provider.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden().fixedSize()
                if run != nil {
                    Button("Stop") { desk.jobs.first { $0.id == run }?.cancel() }
                } else {
                    Button("Search") { search() }.buttonStyle(.borderedProminent).disabled(query.trimmed.isEmpty)
                }
            }
            Text(progress.nonempty ?? "Sends the search terms to \(provider.rawValue). Add selected references to \(desk.state.name(desk.goal)).")
                .font(.callout).foregroundStyle(.secondary)
            if run != nil { ProgressView().controlSize(.small) }
            LazyVStack(alignment: .leading, spacing: 15) {
                ForEach(results) { record in
                    if case .source(let source) = record.content {
                        VStack(alignment: .leading, spacing: 8) {
                            Button { selected = selected == record.id ? nil : record.id } label: {
                                Text(mathLabel: record.title).serif(18).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            }.buttonStyle(.plain)
                            Text(source.citation).foregroundStyle(.secondary).lineLimit(3)
                            if selected == record.id {
                                if !source.abstract.isEmpty { MathPaper(source.abstract, size: 14) }
                                Text("Reuse licence · " + (source.licence.nonempty ?? "Unknown")).font(.caption).textSelection(.enabled)
                            }
                            HStack {
                                if let link = URL(string: source.url), link.scheme == "https" { Link("Source ↗", destination: link) }
                                if source.openPDF != nil { Badge("PDF available", .lake) }
                                Spacer()
                                if let id = saved[record.id] {
                                    Button("Open") { desk.visit(.item(id)) }
                                } else {
                                    Button("Add reference") { keep(record) }
                                    if source.openPDF != nil { Button("Add with PDF") { keep(record, fetch: true) } }
                                }
                            }
                        }
                        Divider()
                    }
                }
            }
        }
    }

    private func search() {
        guard let text = query.nonempty, run == nil else { return }
        results = []
        let service = provider
        progress = "Searching \(service.rawValue)…"
        run = desk.perform("Find literature") { _ in
            defer { run = nil; if results.isEmpty { progress = "No results loaded" } }
            results = try await Catalog.discover(text, via: service)
            progress = "\(results.count) results · \(service.rawValue)"
        }
    }

    private func keep(_ value: Record, fetch: Bool = false) {
        let goal = desk.goal
        desk.perform("Add source") { library in
            var record = try await fetch ? Catalog.downloadPDF(for: value, into: library.vault) : value
            if let goal { record.goals = [goal] }
            let item = try desk.fileMaterial(record)
            saved[value.id] = item.id
            desk.tell("Added \(item.title)")
        }
    }
}
