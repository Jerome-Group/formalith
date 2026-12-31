import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct ProjectReader: View {
    @Environment(MobileWorkspace.self) private var workspace
    let saved: Saved
    let project: Project
    let anchor: Reference?
    @State private var file: String
    @State private var exporting = false
    @State private var exportMessage: String?
    @State private var showSource: Bool

    init(saved: Saved, project: Project, anchor: Reference?) {
        self.saved = saved
        self.project = project
        self.anchor = anchor
        _file = State(initialValue: anchor?.file.flatMap { project.files[$0] != nil ? $0 : nil } ?? project.root)
        _showSource = State(initialValue: anchor?.line != nil)
    }

    var body: some View {
        Group {
            if project.language == .lean {
                if let name = project.declaration.nonempty {
                    Label(name, systemImage: "function").font(.headline.monospaced())
                }
                if let type = project.proofTarget?.nonempty {
                    DisclosureGroup("Requested type") {
                        Text(verbatim: type).font(.callout.monospaced()).textSelection(.enabled)
                    }
                }
            }
            if let basis = project.basis { ReferenceLink(reference: basis) }
            Panel {
                filePicker
                if case .text(let text) = project.files[file] {
                    let remarks = project.remarks.filter { $0.file == file && !$0.resolved }
                    let line = anchor?.file == file ? anchor?.line : nil
                    if file.lowercased().hasSuffix(".ipynb"), let notebook = try? NotebookDocument(text) {
                        Picker("Notebook view", selection: $showSource) {
                            Text("Cells").tag(false)
                            Text("Source").tag(true)
                        }.pickerStyle(.segmented)
                        if showSource { SourceListing(text: text, line: line).id(file) }
                        else if notebook.cells.isEmpty { Subtitle("This notebook has no cells yet.") }
                        else { MathText(parts: notebook.readingParts).id(file) }
                    } else {
                        SourceListing(text: text, line: line).id(file)
                    }
                    if !remarks.isEmpty {
                        Divider()
                        SectionTitle("Remarks")
                        ForEach(remarks) { remark in
                            Subtitle("Line \(remark.line)")
                            if remark.quote.nonempty != nil { Text(mathLabel: remark.quote).font(.callout.monospaced()) }
                            MathText(remark.text)
                        }
                    }
                } else if case .asset(let digest) = project.files[file] {
                    ArtifactLink(name: file, digest: digest)
                }
            }
            Button("Export clean files", systemImage: "square.and.arrow.up") { exporting = true }.buttonStyle(.bordered)
            if let exportMessage { Subtitle(exportMessage) }
            let runs = workspace.state.results(for: saved.id)
            if !runs.isEmpty {
                SectionTitle("Saved results")
                ForEach(runs, id: \.0.id) { saved, result in
                    NavigationLink(value: Destination.record(saved.id)) {
                        Panel {
                            Label(MathLabel.plain(saved.title), systemImage: "chart.xyaxis.line")
                            Subtitle(result.state.rawValue.capitalized + " · " + result.finished.formatted(date: .abbreviated, time: .omitted))
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .onChange(of: saved.revision) { _, _ in
            if project.files[file] == nil { file = project.root }
        }
        .fileImporter(isPresented: $exporting, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                Task {
                    do {
                        let destination = try await workspace.disk.exportProject(saved, to: url)
                        exportMessage = "Saved to " + destination.lastPathComponent
                    } catch { workspace.alert = error.localizedDescription }
                }
            case .failure(let failure): workspace.alert = failure.localizedDescription
            }
        }
    }

    @ViewBuilder private var filePicker: some View {
        if project.files.count > 1 {
            Picker("Open file", selection: $file) {
                ForEach(project.files.keys.sorted(), id: \.self) { path in Text(path).tag(path) }
            }
            .pickerStyle(.menu)
        } else {
            Label(project.root, systemImage: "doc.text").font(.subheadline.weight(.medium))
        }
    }
}

extension NotebookDocument {
    var readingParts: [MathPart] {
        var parts = [MathPart]()
        for (index, cell) in cells.enumerated() {
            let text = Self.lines(cell["source"]) ?? ""
            let label = "Cell \(index + 1)"
            let markdown = Self.type(cell) == .markdown
            parts.append(MathPart(text, role: markdown ? .paragraph : .code, label: markdown ? nil : label))
            for output in cell["outputs"] as? [Fields] ?? [] {
                let data = output["data"] as? Fields
                if let data, let formatted = Self.formattedOutput(data) {
                    parts.append(MathPart(formatted, label: "Saved output"))
                    continue
                }
                let plain = Self.lines(output["text"]) ?? Self.lines(data?["text/plain"]) ?? output["evalue"] as? String
                parts.append(MathPart(plain ?? "Open the notebook on Mac to view this output.", role: .code, label: "Saved output"))
            }
        }
        return parts
    }
}

struct SourceListing: View {
    let text: String
    var line: Int?
    @State private var wrap = true
    @State private var fullFile = false
    @ScaledMetric private var fontSize: CGFloat = 15

    var body: some View {
        let lines = text.components(separatedBy: "\n")
        let target = line.flatMap { lines.indices.contains($0 - 1) ? $0 - 1 : nil }
        let excerpt = target != nil && lines.count > 26 && !fullFile
        let start = excerpt ? max(0, (target ?? 0) - 4) : 0
        let end = excerpt ? min(lines.count, start + 18) : lines.count
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if let target {
                    Text("Line \(target + 1)").font(.subheadline.weight(.semibold))
                }
                Spacer()
                Toggle("Wrap lines", isOn: $wrap)
                    .toggleStyle(.button).font(.subheadline).buttonStyle(.bordered)
                Button("Copy source", systemImage: "doc.on.doc") { UIPasteboard.general.string = text }
                    .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
            }
            let body = listing(lines, start..<end, focus: target)
            if wrap {
                body.frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView(.horizontal) { body.fixedSize() }
                    .scrollIndicators(.visible)
            }
            if excerpt {
                Button("Show full file", systemImage: "rectangle.expand.vertical") { fullFile = true }
            } else if fullFile, target != nil {
                Button("Return to line", systemImage: "return") { fullFile = false }
            }
        }
        .foregroundStyle(Theme.ink)
    }

    private func listing(_ lines: [String], _ range: Range<Int>, focus: Int?) -> some View {
        var source = AttributedString()
        if let focus, range.contains(focus) {
            if range.lowerBound < focus {
                source.append(AttributedString(lines[range.lowerBound..<focus].joined(separator: "\n") + "\n"))
            }
            var highlight = AttributedString(lines[focus])
            highlight.backgroundColor = Theme.mist
            highlight.foregroundColor = Theme.accent
            source.append(highlight)
            if focus + 1 < range.upperBound {
                source.append(AttributedString("\n" + lines[(focus + 1)..<range.upperBound].joined(separator: "\n")))
            }
        } else {
            source = AttributedString(text)
        }
        return Text(source)
            .font(.system(size: fontSize, design: .monospaced)).lineSpacing(3)
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }
}

struct ProjectFields: View {
    @Binding var project: Project
    @State private var file = ""
    @State private var newPath = ""
    @State private var template: ProjectTemplate?
    @State private var error: String?
    @State private var remark = ""
    @State private var line = 1
    @State private var showRemove = false

    init(project: Binding<Project>) {
        _project = project
        _file = State(initialValue: project.wrappedValue.writingFile)
    }

    var body: some View {
        Section("Project") {
            if project.language == .lean { TextField("Declaration to check", text: $project.declaration) }
            let entries = project.files.keys.filter { project.files[$0]?.text != nil }.sorted()
            if entries.count > 1 {
                Picker("Entry file", selection: $project.root) {
                    ForEach(entries, id: \.self) { path in Text(path).tag(path) }
                }
            }
            if project.files.count > 1 {
                Picker("Edit file", selection: $file) {
                    ForEach(project.files.keys.sorted(), id: \.self) { path in Text(path).tag(path) }
                }
            } else {
                LabeledContent("File", value: project.root)
            }
            if project.files[file]?.text != nil {
                if file == "sections/abstract.tex", project.files[file]?.text?.isEmpty == true {
                    Button("Insert abstract environment", systemImage: "text.badge.plus") {
                        fileText.wrappedValue = "\\begin{abstract}\n\n\\end{abstract}\n"
                    }
                }
                let ext = (file as NSString).pathExtension.lowercased()
                if ext == "ipynb" {
                    NotebookFields(source: fileText).id(file)
                } else {
                    SourceEditor(text: fileText, language: ext, names: project.completionNames, label: file + " source")
                        .frame(minHeight: 240).id(file)
                }
            } else if file.nonempty != nil {
                Subtitle("Binary asset")
            }
            if !file.isEmpty, file != project.root {
                Button("Remove this file", systemImage: "trash", role: .destructive) { showRemove = true }
            }
        }
        Section("New file") {
            TextField("Relative path, e.g. sections/proof.tex", text: $newPath)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
            NewFilePicker(path: newPath, selection: $template)
            Button("Add file", systemImage: "plus", action: addFile).disabled(newPath.nonempty == nil)
            if let error { Text(error).foregroundStyle(.red) }
        }
        if project.files[file]?.text != nil {
            Section("File remarks") {
                ForEach($project.remarks) { $item in
                    if item.file == file {
                        Text("Line \(item.line)")
                        TextField("Remark", text: $item.text, axis: .vertical)
                        Toggle("Resolved", isOn: $item.resolved)
                    }
                }
                Stepper("Line: \(line)", value: $line, in: 1...max(1, contents.count))
                TextField("New remark", text: $remark, axis: .vertical)
                Button("Add remark", systemImage: "plus.bubble") {
                    let safeLine = min(max(line, 1), contents.count)
                    guard let comment = remark.nonempty, safeLine > 0 else { return }
                    project.remarks.append(Project.Remark(file: file, line: safeLine, text: comment, quote: contents[safeLine - 1]))
                    remark = ""
                }.disabled(remark.nonempty == nil)
            }
        }
        Color.clear.frame(height: 0)
            .listRowBackground(Color.clear)
            .accessibilityHidden(true)
            .onChange(of: file) { _, _ in line = 1 }
            .confirmationDialog("Remove \(file) from the draft?", isPresented: $showRemove, titleVisibility: .visible) {
                Button("Remove file", role: .destructive) {
                    project.files.removeValue(forKey: file)
                    file = project.root
                }
            }
    }

    private var contents: [String] { (project.files[file]?.text ?? "").components(separatedBy: .newlines) }

    private var fileText: Binding<String> {
        let path = file
        return Binding(get: { project.files[path]?.text ?? "" }, set: { project.files[path] = .text($0) })
    }

    private func addFile() {
        let path = newPath.trimmed
        do {
            try Project.checkPath(path)
            guard project.files[path] == nil else { throw Problem.message("This file already exists.") }
            var updated = project
            updated.files[path] = .text(try ProjectTemplate.newFile(at: path, selection: template))
            try updated.validate()
            project = updated
            file = path
            newPath = ""
            template = nil
            error = nil
        } catch let failure {
            error = failure.localizedDescription
        }
    }
}

struct ArtifactLink: View {
    @Environment(MobileWorkspace.self) private var workspace
    let name: String
    let digest: String
    @State private var preview: PreviewFile?

    var body: some View {
        Button(name, systemImage: "doc.viewfinder") {
            Task {
                do {
                    let data = try await workspace.disk.data(digest)
                    let container = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                    try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
                    let filename = URL(fileURLWithPath: name).lastPathComponent
                    let target = container.appendingPathComponent(filename == "." || filename == "/" || filename == ".." ? "Artifact" : filename)
                    try data.write(to: target, options: .atomic)
                    preview = PreviewFile(url: target)
                } catch { workspace.alert = error.localizedDescription }
            }
        }
        .sheet(item: $preview) { item in
            NavigationStack {
                QuickLookFile(url: item.url)
                    .navigationTitle(item.url.lastPathComponent)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Done") { preview = nil } }
                        ToolbarItem(placement: .primaryAction) {
                            ShareLink(item: item.url) { Label("Share artifact", systemImage: "square.and.arrow.up") }
                        }
                    }
            }
            .onDisappear { try? FileManager.default.removeItem(at: item.url.deletingLastPathComponent()) }
        }
    }
}

private struct PreviewFile: Identifiable {
    let url: URL
    var id: URL { url }
}

private struct QuickLookFile: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
    }
}
