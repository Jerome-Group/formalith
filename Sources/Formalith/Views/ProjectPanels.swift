import SwiftUI

struct FilePanel: View {
    @EnvironmentObject var desk: Desk
    @Environment(\.dismiss) var dismiss
    let item: Saved
    @Binding var project: Project
    @ObservedObject var session: ProjectSession
    @State private var name = ""
    @State private var rename: String?
    @State private var removing: String?
    @State private var issue = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SheetTop("Project files")
            Text("The entry file is used for builds and runs. Update any file references after moving or renaming a file.").foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(project.files.keys.sorted(), id: \.self) { file in
                        HStack {
                            Button { session.path = file; session.showing = .source; dismiss() } label: {
                                Label(file, systemImage: project.files[file]?.text == nil ? "photo" : "doc.text").lineLimit(1)
                            }.buttonStyle(.plain)
                            Spacer()
                            if file == project.root { Badge("Entry") }
                            Menu {
                                Button("Rename or move") { name = file; rename = file }
                                Button("Make entry file") { project.root = file }
                                    .disabled(Transfer.language((file as NSString).pathExtension) != project.language || project.files[file]?.text == nil)
                                Button("Remove…", role: .destructive) { removing = file }.disabled(file == project.root)
                            } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize()
                        }.padding(.vertical, 5)
                        Divider()
                    }
                }
            }.frame(height: 240)
            if let rename { Text("Renaming " + rename).font(.caption) }
            HStack {
                TextField("Relative path, e.g. sections/lemma.tex", text: $name).field().onSubmit { save() }
                if rename != nil { Button("Cancel") { rename = nil; name = "" } }
                Button(rename == nil ? "Create file" : "Rename") { save() }.disabled(name.trimmed.isEmpty)
            }
            if !issue.isEmpty { Text(issue).foregroundStyle(Color.rust) }
            HStack {
                Button("Add files or folders…") { importFiles() }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.sheetSurface(585).confirmationDialog("Remove this file from the current version?",
                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) {
                guard let file = removing else { return }
                project.files.removeValue(forKey: file)
                if session.path == file { session.path = project.root }
                removing = nil
            }
        }
    }

    private func save() {
        guard let filename = name.nonempty else { return }
        do {
            var next = project
            if let rename { try next.move(rename, to: filename) }
            else { try next.addText(filename) }
            project = next
            session.path = filename
            session.showing = .source
            name = ""
            rename = nil
            issue = ""
        } catch { issue = error.localizedDescription }
    }

    private func importFiles() {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = true
        picker.allowsMultipleSelection = true
        guard picker.runModal() == .OK else { return }
        do {
            var next = project
            let transfer = try Transfer(library: desk.store())
            for url in picker.urls {
                let files = try transfer.readFiles(url)
                for (name, value) in files {
                    let path = url.hasDirectoryPath ? url.lastPathComponent + "/" + name : name
                    guard next.files[path] == nil else { throw Problem.message("\(path) already exists.") }
                    next.files[path] = value
                }
            }
            try next.validate()
            project = next
            issue = ""
        } catch { issue = error.localizedDescription }
    }
}

struct CitationPanel: View {
    @EnvironmentObject var desk: Desk
    @Environment(\.dismiss) var dismiss
    let item: Saved
    @Binding var project: Project
    @ObservedObject var session: ProjectSession
    @State private var query = ""
    @State private var issue = ""
    private var matches: [Saved] {
        desk.state.records(.source).filter { entry in
            query.isEmpty || entry.title.localizedCaseInsensitiveContains(query) || entry.record.text.localizedCaseInsensitiveContains(query)
        }.sorted { $0.record.belongs(to: desk.goal) && !$1.record.belongs(to: desk.goal) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            SheetTop("Cite a source")
            Text("Insert a citation at the cursor and update the project bibliography. The citation retains the source revision.")
                .foregroundStyle(.secondary)
            TextField("Filter by title, author or DOI", text: $query).field()
            ScrollView {
                LazyVStack(alignment: .leading) {
                    ForEach(matches) { source in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(source.title).fontWeight(.medium).lineLimit(2)
                                Text(source.record.content.source?.citation ?? "").foregroundStyle(.secondary).lineLimit(2)
                                if let existing = project.citations.first(where: { $0.source.record == source.id }) {
                                    Text(existing.key + (existing.pinned == true ? " · Pinned" : " · Already cited")).font(.caption.monospaced())
                                    if existing.source.revision != source.revision { ReferenceButton(ref: existing.source) }
                                    Button(existing.pinned == true ? "Resume automatic updates" : "Pin bibliography entry") {
                                        guard let index = project.citations.firstIndex(of: existing) else { return }
                                        project.citations[index].pinned = existing.pinned != true
                                        desk.attempt { try desk.flush(); Task { await desk.refresh() } }
                                    }.buttonStyle(.link).font(.caption)
                                }
                            }
                            Spacer()
                            Button("Cite") { insert(source) }
                        }.padding(.vertical, 6)
                        Divider()
                    }
                    if matches.isEmpty { Empty("No matching sources", "Import papers or a bibliography from the library.") }
                }
            }.frame(height: 290)
            if !issue.isEmpty { Text(issue).foregroundStyle(Color.rust) }
        }.sheetSurface(610)
    }

    private func insert(_ source: Saved) {
        do {
            guard (session.path as NSString).pathExtension.lowercased() == "tex",
                  let editor = session.cursor.text, session.showing != .preview,
                  editor.string == project.files[session.path]?.text else {
                throw Problem.message("Place the cursor in a TeX source file first.")
            }
            let captured = editor.selectedRange()
            let original = editor.string
            guard NSMaxRange(captured) <= original.utf16.count else { throw Problem.message("Place the cursor again.") }
            var next = project
            let key = try next.cite(source)
            guard let changed = next.files[session.path]?.text else { return }
            let prefix = (original as NSString).substring(to: captured.location)
            var position = captured.location
            if !changed.hasPrefix(prefix) {
                let suffix = (original as NSString).substring(from: captured.location)
                guard changed.hasSuffix(suffix) else { throw Problem.message("Place the cursor inside the document body.") }
                position = changed.utf16.count - suffix.utf16.count
            }
            let insertion = "\\cite{\(key)}"
            let range = NSRange(location: position, length: captured.length)
            guard NSMaxRange(range) <= changed.utf16.count else { throw Problem.message("The selection changed.") }
            next.files[session.path] = .text((changed as NSString).replacingCharacters(in: range, with: insertion))
            project = next
            try desk.flush()
            dismiss()
            DispatchQueue.main.async {
                if position + insertion.utf16.count <= editor.string.utf16.count {
                    editor.setSelectedRange(NSRange(location: position + insertion.utf16.count, length: 0))
                }
            }
        } catch { issue = error.localizedDescription }
    }
}

struct RemarksPanel: View {
    @Environment(\.dismiss) var dismiss
    var item: Saved
    @Binding var project: Project
    @ObservedObject var session: ProjectSession
    @State private var value = ""
    @State private var resolved = false
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            SheetTop("Review comments")
            Text(session.path + " · line \(session.cursor.line)").font(.caption.monospaced())
            if !session.cursor.selection.isEmpty { Text(session.cursor.selection).lineLimit(3).foregroundStyle(.secondary) }
            LabeledText("Comment", $value, "Ask about a step or flag a revision", lines: 3)
            HStack {
                Toggle("Include resolved", isOn: $resolved)
                Spacer()
                Button("Add comment") {
                    project.remarks.append(.init(file: session.path, line: session.cursor.line, text: value, quote: session.cursor.selection))
                    value = ""
                }.disabled(value.trimmed.isEmpty)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(project.remarks.filter { resolved || !$0.resolved }) { mark in
                        HStack {
                            Button("\(mark.file) · \(mark.line)") { session.jump(mark.file, line: mark.line); dismiss() }.buttonStyle(.link)
                            Spacer()
                            Button(mark.resolved ? "Reopen" : "Resolve") {
                                if let index = project.remarks.firstIndex(where: { $0.id == mark.id }) { project.remarks[index].resolved.toggle() }
                            }
                        }
                        if let quote = mark.quote.nonempty { Text(quote).foregroundStyle(.secondary).lineLimit(4) }
                        Text(mark.text).textSelection(.enabled)
                        Divider()
                    }
                }
            }.frame(height: 235)
        }.sheetSurface(560)
    }
}

struct ReturnPanel: View {
    @EnvironmentObject private var desk: Desk
    @Environment(\.dismiss) private var dismiss
    let item: Saved
    let copies: [WorkingCopy.Summary]
    @State private var history: [Saved] = []
    @State private var base = ""
    @State private var from: URL?
    @State private var selected: UUID?
    @State private var comparison: ExternalComparison?
    @State private var issue = ""
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SheetTop("Compare returned copy").disabled(busy)
            Text(item.title + " · " + (item.record.content.project?.root ?? "")).fontWeight(.medium)
            HStack {
                if !copies.isEmpty {
                    Menu("Working copies on this Mac") {
                        ForEach(copies) { entry in
                            Button(name(entry)) {
                                selected = entry.id
                                from = nil
                                load()
                            }
                        }
                    }.fixedSize()
                }
                Button("Choose folder or ZIP…") { choose() }
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                if let selected, let current = copies.first(where: { $0.id == selected }) {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: current.folder)])
                    }
                }
            }.disabled(busy)
            if let selected, let entry = copies.first(where: { $0.id == selected }) {
                Text(name(entry) + " · created from " + entry.revision.shortDigest).font(.caption.monospaced())
                Text("Compare changes since the last review of this copy. Saving here leaves your external folder intact.")
                    .foregroundStyle(.secondary)
            } else {
                Text("Select the version you shared. Missing files count as proposed deletions.").foregroundStyle(.secondary)
                HStack {
                    Picker("Shared version", selection: $base) {
                        Text("Choose version").tag("")
                        ForEach(history, id: \.revision) { saved in
                            Text(saved.date.formatted() + " · " + saved.revision.shortDigest).tag(saved.revision)
                        }
                    }.onChange(of: base) { _, _ in if from != nil { load() } }
                    if let from { Text(from.lastPathComponent).lineLimit(1).help(from.path) }
                }.disabled(busy)
            }
            if let binding = Binding($comparison) {
                if binding.wrappedValue.plan.changes.isEmpty { Text("No incoming file changes.") }
                else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(binding.plan.changes) { value in FileComparison(value: value) }
                        }
                    }.frame(height: min(350, desk.viewport.height * 0.41)).disabled(busy)
                }
            }
            if !issue.isEmpty { Text(issue).foregroundStyle(Color.rust).lineLimit(3).textSelection(.enabled) }
            HStack {
                if selected != nil || from != nil { Button("Compare again") { load() } }
                Spacer()
                Button("Save combined version") { apply() }
                    .disabled(comparison?.plan.resolved != true || comparison?.plan.changes.isEmpty != false)
            }.disabled(busy)
        }.sheetSurface(735).interactiveDismissDisabled(busy).onAppear {
            do {
                try desk.flush()
                history = try desk.store().history(item.id)
                if history.count == 1 { base = history[0].revision }
                selected = copies.first { ($0.changes ?? 0) > 0 }?.id ?? copies.first?.id
                if selected != nil { load() }
            } catch { issue = error.localizedDescription }
        }
    }

    private func name(_ value: WorkingCopy.Summary) -> String {
        let count = value.changes.map { $0 == 1 ? "1 change" : "\($0) changes" } ?? "Unavailable"
        return "\(value.created.formatted()) · \(value.id.uuidString.prefix(6)) · \(count)"
    }

    private func choose() {
        let pick = NSOpenPanel()
        pick.canChooseFiles = true
        pick.canChooseDirectories = true
        guard pick.runModal() == .OK, let url = pick.url else { return }
        comparison = nil
        guard url.hasDirectoryPath || url.pathExtension.lowercased() == "zip" else { issue = "Choose a project folder or ZIP."; return }
        selected = nil
        from = url
        load()
    }

    private func load() {
        guard !busy, let lib = desk.library else { return }
        issue = ""
        comparison = nil
        let prior = history.first(where: { $0.revision == base })
        let key = selected, url = from, id = item.id
        guard key != nil || (url != nil && prior != nil) else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                comparison = try await Task.detached {
                    let current = try lib.get(id)
                    if let key {
                        let copy = try WorkingCopy.open(key, project: id, in: lib)
                        return try ExternalComparison(in: lib, project: current, copy: copy)
                    }
                    guard let prior, let url else { throw Problem.message("Select a shared version and folder first.") }
                    return try ExternalComparison(in: lib, project: current, base: prior, url: url)
                }.value
            } catch { issue = error.localizedDescription }
        }
    }

    private func apply() {
        guard let check = comparison, !busy else { return }
        do {
            try desk.flush()
            let lib = try desk.store()
            busy = true
            Task {
                defer { busy = false }
                do {
                    let merged = try await Task.detached { try check.apply(in: lib) }.value
                    desk.accept(merged)
                    dismiss()
                } catch { issue = error.localizedDescription }
            }
        } catch { issue = error.localizedDescription }
    }
}

struct FileComparison: View {
    @Binding var value: ProjectReturn.Change

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(value.path).font(.callout.monospaced())
                if value.conflict { Badge("Both changed", .rust) }
                if value.incoming == nil { Badge("Removed", .rust) }
                Spacer()
                Picker("Use", selection: $value.choice) {
                    Text("Choose").tag(ProjectReturn.Choice?.none)
                    ForEach(ProjectReturn.Choice.allCases, id: \.self) { choice in
                        if choice != .custom || (value.local?.text != nil && value.incoming?.text != nil) { Text(choice.rawValue).tag(Optional(choice)) }
                    }
                }.labelsHidden().frame(width: 145)
            }
            DisclosureGroup("Compare") {
                HStack(alignment: .top) {
                    version("Shared", value.base)
                    version("Local", value.local)
                    version("Incoming", value.incoming)
                }
            }
            if value.choice == .custom {
                TextEditor(text: Binding(get: { value.custom ?? value.local?.text ?? "" }, set: { value.custom = $0 }))
                    .font(.callout.monospaced()).frame(height: 155)
            }
            Divider()
        }
    }

    private func version(_ label: String, _ value: FileValue?) -> some View {
        VStack(alignment: .leading) {
            Text(label).subhead()
            let text: String = {
                switch value {
                case .asset(let hash): return "File · " + hash.shortDigest
                case .text(let string): return string
                case nil: return "Absent"
                }
            }()
            ScrollView { OutputText(text: text) }.frame(height: 200)
        }.frame(maxWidth: .infinity)
    }
}
