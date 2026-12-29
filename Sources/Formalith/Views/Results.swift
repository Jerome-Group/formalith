import SwiftUI

extension ResultRecord {
    var colour: Color {
        switch state {
        case .completed: return .jade
        case .failed, .incomplete: return .rust
        case .cancelled: return .secondary
        }
    }
}

struct CalculatorPage: View {
    @EnvironmentObject var desk: Desk
    @State private var expression = ""
    @State private var run: UUID?
    @State private var current: UUID?
    @FocusState private var focus: Bool
    private var results: [Saved] {
        desk.state.records(.result, goal: desk.goal).filter { if case .result(let value) = $0.record.content { return value.action == "Calculation" }; return false }
    }

    var body: some View {
        PaperScroll {
            HStack {
                Text("Calculator").serif(28)
                Spacer()
                Badge("SymPy")
            }
            TextField("Enter an expression", text: $expression, axis: .vertical)
                .font(.system(size: 17, design: .monospaced)).lineLimit(2...6).field().focused($focus).onSubmit { evaluate() }
            HStack {
                Menu("Examples") {
                    ForEach(["factor(x^4-1)", "integrate(x^2, (x,0,1))", "det(Matrix([[2,3],[4,5]]))", "diff(exp(x)*sin(x),x)", "series(sin(x),x,0,7)", "solve(x^2-7,x)"], id: \.self) { text in
                        Button(text) { expression = text }
                    }
                }.fixedSize()
                Spacer()
                if let run {
                    ProgressView().controlSize(.small)
                    Button("Stop") { desk.jobs.first { $0.id == run }?.cancel() }
                } else { Button("Evaluate") { evaluate() }.keyboardShortcut(.return, modifiers: [.command]).buttonStyle(.borderedProminent) }
            }
            if let id = current, let item = desk.state.current[id], case .result(let result) = item.record.content {
                RunSummary(item: item, result: result)
            }
            SectionTitle("Calculations", results.count)
            LazyVStack(spacing: 0) {
                ForEach(results) { result in
                    EntryRow(item: result, detail: result.record.text.clipped(130), showDate: true) {
                        if case .result(let value) = result.record.content { expression = value.source; current = result.id }
                    }
                    Divider()
                }
            }
        }.onAppear { focus = true }
    }

    private func evaluate() {
        guard let input = expression.nonempty, run == nil else { return }
        let goal = desk.goal
        run = desk.perform("Calculation") { library in
            defer { run = nil }
            let output = try await Runner(library).calculate(input, goal: goal)
            let saved = try desk.add(output.record, author: "Calculator", navigate: false)
            current = saved.id
        }
    }
}

struct RunSummary: View {
    @EnvironmentObject var desk: Desk
    var item: Saved
    var result: ResultRecord
    var links = true
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Badge(result.state.rawValue.capitalized, result.colour)
                Text(result.action).fontWeight(.medium)
                if let input = result.input, desk.state.current[input.record]?.revision != input.revision { Badge("Earlier input", .rust) }
                Spacer()
                if links { Button("Details") { desk.visit(.item(item.id)) }.buttonStyle(.link) }
            }
            if let digest = result.files["value.tex"], let data = try? desk.library?.vault.data(digest) {
                MathPaper("$$\n" + String(decoding: data, as: UTF8.self) + "\n$$", size: 19)
            }
            if !result.output.isEmpty {
                OutputText(text: result.readerOutput)
            }
            if let check = result.comparison {
                HStack {
                    Badge(check.matched ? "Matched" : "Different", check.matched ? .jade : .rust)
                    Text("Expected \(check.condition) · observed \(check.observed)").font(.callout.monospaced()).textSelection(.enabled)
                }
            }
            if !result.diagnostics.isEmpty {
                OutputText(text: result.diagnostics, warning: true)
            }
            ForEach(result.files.keys.sorted().filter { ["png", "jpg", "jpeg"].contains(($0 as NSString).pathExtension.lowercased()) }, id: \.self) { name in
                if let digest = result.files[name] { ImageArtifact(name: name, digest: digest) }
            }
            HStack {
                Button("Discuss") { desk.askAbout(item.reference(quote: result.output.clipped(1800))) }
                Button("Save in a note") { saveNote() }
                if result.files["calculation.py"] != nil {
                    Menu("Continue in Lab") {
                        Button("Python script") { develop(.script) }
                        Button("Jupyter notebook") { develop(.notebook) }
                    }.fixedSize()
                }
                Spacer()
                Glyph("Copy output", "doc.on.doc") { copyString(result.output) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).tableSurface()
    }

    private func develop(_ kind: Project.Kind) {
        desk.attempt { try desk.add(desk.store().develop(item, as: kind)) }
    }

    private func saveNote() {
        desk.attempt {
            var blocks = [Block(role: .code, text: result.source, author: "Input")]
            blocks.append(Block(role: .observation, text: "\(result.action) · \(result.state.rawValue)", citations: [item.ref], author: "Tool"))
            if let hash = result.files["value.tex"], let bytes = try? desk.library?.vault.data(hash) {
                blocks.append(Block(role: .equation, text: String(decoding: bytes, as: UTF8.self), author: "Tool"))
            } else { blocks.append(Block(role: .code, text: result.readerOutput + "\n" + result.diagnostics, author: "Tool")) }
            let note = Note(type: .journal, originGoal: desk.goal, blocks: blocks, sources: [item.ref], draft: true)
            try desk.add(Record(title: "\(item.title) · \(result.action)", content: .note(note), goals: item.record.goals))
        }
    }
}

struct OutputText: View {
    var text: String
    var warning = false
    @State private var expanded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: expanded ? text : text.clipped(6000)).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                .foregroundStyle(warning ? Color.rust : Color.primary).frame(maxWidth: .infinity, alignment: .leading)
            if text.count > 6000 { Button(expanded ? "Collapse" : "Show full output") { expanded.toggle() }.buttonStyle(.link) }
        }
    }
}

struct ImageArtifact: View {
    @EnvironmentObject var desk: Desk
    var name: String
    var digest: String
    @State private var image: NSImage?
    var body: some View {
        VStack {
            if let image { Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 390) }
            Text(name).font(.caption).foregroundStyle(.secondary)
        }.task(id: digest) {
            guard let lib = desk.library else { return }
            if let data = try? await Task.detached(operation: { try lib.vault.data(digest) }).value {
                image = NSImage(data: data)
            }
        }
    }
}

struct ResultPage: View {
    @EnvironmentObject var desk: Desk
    var item: Saved
    var result: ResultRecord
    @State private var notebook: NotebookDocument?
    var body: some View {
        PaperScroll {
            HStack {
                Text(item.title).serif(24)
                Spacer()
                Button("Export…") { desk.panel = .export(item) }
            }
            if let input = result.input {
                HStack {
                    ReferenceButton(ref: input)
                    Spacer()
                    Button("Reopen captured inputs") { reopen() }
                }
            }
            RunSummary(item: item, result: result, links: false)
            ForEach(result.files.keys.sorted().filter { ["csv", "tsv"].contains(($0 as NSString).pathExtension.lowercased()) }, id: \.self) { name in
                if let digest = result.files[name] { SeriesPlot(item: item, name: name, digest: digest).id(digest) }
            }
            if let notebook {
                ForEach(notebook.cells.indices, id: \.self) { index in
                    NotebookOutput(cell: notebook.cells[index], showInput: true).tableSurface()
                }
            }
            if let library = desk.library, let digest = result.files["manuscript.pdf"] ?? result.files["partial.pdf"] {
                ReadOnlyPDF(library: library, digest: digest).frame(height: 500)
            }
            DisclosureGroup("Exact input") { OutputText(text: result.source).tableSurface() }
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle("Environment")
                Text(result.environment.nonempty ?? "Version information unavailable").font(.callout.monospaced()).textSelection(.enabled)
                Text(result.started.formatted(date: .abbreviated, time: .standard) + " – " + result.finished.formatted(date: .omitted, time: .standard))
                    .foregroundStyle(.secondary)
                ForEach(result.files.keys.sorted(), id: \.self) { key in
                    HStack {
                        Text(key)
                        Spacer()
                        if let hash = result.files[key] {
                            Button(hash.shortDigest) { copyString(hash) }.buttonStyle(.link).font(.caption.monospaced())
                            Button("Save…") { save(hash, name: key) }
                        }
                    }
                }
                if let trace = result.execution { Button("Inspect tool receipt") { inspect(trace) } }
            }.tableSurface()
        }.task(id: item.revision) {
            guard let hash = result.files["output.ipynb"], let lib = desk.library else { return }
            do { notebook = try NotebookDocument(String(decoding: lib.vault.data(hash), as: UTF8.self)) }
            catch { desk.report(error) }
        }
    }
    private func reopen() {
        desk.attempt {
            let transfer = try Transfer(library: desk.store())
            let files = try transfer.runFiles(item, including: nil).mapValues { value in FileValue.asset(try transfer.library.vault.put(value)) }
            var record = try transfer.importRun(files, goal: desk.goal)
            record.title = "Replay · \(item.title)"
            record.goals = item.record.goals
            record.content.project?.basis = item.ref
            try desk.add(record)
        }
    }

    private func save(_ hash: String, name: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (name as NSString).lastPathComponent
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        desk.attempt { try desk.store().vault.data(hash).write(to: destination, options: .atomic) }
    }
    private func inspect(_ hash: String) {
        desk.attempt {
            let object = try JSONSerialization.jsonObject(with: desk.store().vault.data(hash))
            var fields = object as? [String: Any] ?? [:]
            for key in ["stdout", "stderr"] {
                if let encoded = fields[key] as? String, let bytes = Data(base64Encoded: encoded) {
                    fields[key] = String(decoding: bytes, as: UTF8.self)
                }
            }
            let data = try JSONSerialization.data(withJSONObject: fields, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            desk.panel = .inspect("Tool receipt", String(decoding: data, as: UTF8.self))
        }
    }
}
