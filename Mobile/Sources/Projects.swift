import QuickLook
import SwiftUI
import UniformTypeIdentifiers

struct ProjectReader: View {
    @Environment(MobileWorkspace.self) private var workspace
    let saved: Saved
    let project: Project
    let anchor: Reference?
    @State private var file = ""
    @State private var exporting = false
    @State private var exportMessage: String?

    var body: some View {
        Group {
            SectionTitle("Project files")
            Panel {
                filePicker
                if case .text(let text) = project.files[file] {
                    let remarks = project.remarks.filter { $0.file == file && !$0.resolved }
                    if let line = anchor?.line, anchor?.file == file {
                        Subtitle("Saved reference · line \(line)")
                        if anchor?.quote.nonempty != nil { Text(anchor?.quote ?? "").font(.callout.monospaced()).textSelection(.enabled) }
                    }
                    Divider()
                    ScrollView(.horizontal) {
                        Text(text).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if !remarks.isEmpty {
                        Divider()
                        SectionTitle("Remarks")
                        ForEach(remarks) { remark in
                            Subtitle("Line \(remark.line)")
                            if remark.quote.nonempty != nil { Text(remark.quote).font(.callout.monospaced()) }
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
                            Label(saved.title, systemImage: "chart.xyaxis.line")
                            Subtitle(result.state.rawValue.capitalized + " · " + result.finished.formatted(date: .abbreviated, time: .omitted))
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .onAppear { file = anchor?.file.flatMap { project.files[$0] != nil ? $0 : nil } ?? project.root }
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

    private var filePicker: some View {
        Picker("Open file", selection: $file) {
            ForEach(project.files.keys.sorted(), id: \.self) { path in Text(path).tag(path) }
        }
        .pickerStyle(.menu)
    }
}

struct ProjectFields: View {
    @Binding var project: Project
    @State private var file = ""
    @State private var newPath = ""
    @State private var error: String?
    @State private var remark = ""
    @State private var line = 1
    @State private var showRemove = false

    var body: some View {
        Section("Project") {
            if project.language == .lean { TextField("Declaration to check", text: $project.declaration) }
            Picker("Entry file", selection: $project.root) {
                ForEach(project.files.keys.filter { project.files[$0]?.text != nil }.sorted(), id: \.self) { path in
                    Text(path).tag(path)
                }
            }
            Picker("Edit file", selection: $file) {
                ForEach(project.files.keys.sorted(), id: \.self) { path in Text(path).tag(path) }
            }
            if project.files[file]?.text != nil {
                TextEditor(text: fileText)
                    .font(.system(.body, design: .monospaced))
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .frame(minHeight: 275)
                    .accessibilityLabel(file + " source")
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
            .onAppear { if file.isEmpty { file = project.root } }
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
            updated.files[path] = .text("")
            try updated.validate()
            project = updated
            file = path
            newPath = ""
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
