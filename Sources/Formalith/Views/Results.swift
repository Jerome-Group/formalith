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
    @EnvironmentObject private var desk: Desk
    @State private var draft = CalculationDraft()
    @State private var run: UUID?
    @State private var current: UUID?
    @State private var drawing: SketchDraft?
    @State private var showAll = false

    private var results: [Saved] {
        desk.state.records(.result, goal: desk.goal).filter {
            if case .result(let value) = $0.record.content { return value.action == "Calculation" }
            return false
        }
    }

    var body: some View {
        let assistant = CalculationInterpreter(options: AgentOptions.load())
        PaperScroll {
            VStack(alignment: .leading, spacing: 7) {
                Text("Calculator").serif(28)
                Text("Type the math, ask in words or drop in a screenshot. Check the expression, then calculate.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            CalculationEntry(draft: $draft, busy: run != nil,
                             assistant: desk.connectedSpace == nil
                                 ? assistant.pick.label + (assistant.options.route == .codexChatGPT ? " · Codex" : " · Paid API")
                                 : MathProfile.routine.label + " · " + desk.link.name,
                             host: desk.connectedSpace == nil ? nil : desk.link.name,
                             draw: startDrawing, interpret: { interpret($0, with: assistant) }, calculate: evaluate,
                             stop: { desk.jobs.first { $0.id == run }?.cancel() })
            if let id = current, let item = desk.state.current[id], case .result(let result) = item.record.content,
               result.source == draft.formula {
                RunSummary(item: item, result: result)
            } else if draft.input.empty {
                CalculationExamples { draft.input = CalculationInput(text: $0) }
            }
            let previous = results.filter { $0.id != current || draft.formula == nil }
            if !previous.isEmpty { history(previous) }
        }
        .sheet(item: $drawing) { page in
            NoteDrawing(draft: page, attached: { item in
                if let name = item.record.content.note?.sketch?.preview {
                    draft.input.image = try CalculationImage.prepare(desk.store().vault.data(name))
                }
                drawing = nil
            }, cancel: { drawing = nil })
            .modifier(SheetDismissal(.confirm))
        }
        .onChange(of: draft.expression) { _, new in
            if let current, case .result(let value) = desk.state.current[current]?.record.content,
               value.source != new { self.current = nil }
        }
        .onChange(of: desk.library?.id) { _, _ in reset() }
        .onChange(of: desk.goal) { _, _ in reset() }
    }

    private func history(_ list: [Saved]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionTitle("Previous calculations", list.count)
                Spacer()
                if list.count > 5 { Button(showAll ? "Show recent" : "Show all") { showAll.toggle() }.buttonStyle(.link) }
            }
            LazyVStack(spacing: 0) {
                ForEach(list.prefix(showAll ? list.count : 5)) { item in
                    if case .result(let result) = item.record.content {
                        EntryRow(item: item, detail: result.output.nonempty?.clipped(150) ?? result.state.rawValue, showDate: true) {
                            draft.input = CalculationInput(text: result.source)
                            current = item.id
                        }.disabled(run != nil)
                        Divider()
                    }
                }
            }
        }
    }

    private func reset() {
        desk.jobs.first { $0.id == run }?.cancel()
        draft = CalculationDraft()
        current = nil
        drawing = nil
    }

    private func startDrawing() {
        guard let library = desk.library else { return }
        drawing = SketchDraft(workspace: library.id, title: "Calculation", grid: UserDefaults.standard.object(forKey: "ink.grid") as? Bool ?? true,
                              goal: desk.goal, origin: nil)
    }

    private func interpret(_ input: CalculationInput, with assistant: CalculationInterpreter) {
        let latest = AgentOptions.load()
        guard run == nil, input == draft.input, !input.empty else { return }
        guard assistant.options.route == latest.route, CalculationInterpreter(options: latest).pick == assistant.pick else {
            draft.failure = "The selected model changed. Check the destination and try again."
            return
        }
        let goal = desk.goal
        draft.failure = nil
        run = desk.perform("Read calculation", finish: { run = nil }) { library in
            do {
                let reading: CalculationReading
                if let space = desk.connectedSpace {
                    let mac = MacAssistant.host(try desk.link.online(space.id), space.id)
                    guard case .review(let value) = try await mac.calculate(.interpret(input)) else { throw NearbyFailure.calculator }
                    reading = value
                } else { reading = try await assistant.interpret(input, workspace: library.id, goal: goal) }
                guard !Task.isCancelled, desk.library === library, goal == desk.goal, input == draft.input else { return }
                draft.reading = reading
            } catch {
                if !Task.isCancelled, input == draft.input { draft.failure = error.localizedDescription }
            }
        }
    }

    private func evaluate(_ input: String) {
        guard input == draft.formula, run == nil else { return }
        let goal = desk.goal
        draft.failure = nil
        current = nil
        run = desk.perform("Calculation", finish: { run = nil }) { library in
            if let local = ComputedValue.local(input) {
                let saved = try local.save(in: library, goal: goal)
                desk.accept(saved)
                current = saved.id
            } else if let space = desk.connectedSpace {
                let mac = MacAssistant.host(try desk.link.online(space.id), space.id)
                guard case .computed(let answer) = try await mac.calculate(.evaluate(input)) else { throw NearbyFailure.calculator }
                guard !Task.isCancelled, desk.library === library, goal == desk.goal else { return }
                let saved = try answer.save(in: library, goal: goal)
                desk.accept(saved)
                current = saved.id
            } else {
                let output = try await Runner(library).calculate(input, goal: goal)
                guard !Task.isCancelled, desk.library === library, goal == desk.goal else { return }
                let saved = try desk.add(output.record, author: "Calculator", navigate: false)
                current = saved.id
            }
        }
    }
}

struct RunSummary: View {
    @EnvironmentObject var desk: Desk
    var item: Saved
    var result: ResultRecord
    var links = true
    var showDiagnostics = true
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Badge(result.state.rawValue.capitalized, result.colour)
                Text(result.action).fontWeight(.medium)
                if let input = result.input, desk.state.current[input.record]?.revision != input.revision { Badge("Earlier input", .rust) }
                Spacer()
                if links { Button("Details") { desk.visit(.item(item.id)) }.buttonStyle(.link) }
            }
            if let digest = result.files["work.tex"] ?? result.files["value.tex"], let data = try? desk.library?.vault.data(digest) {
                MathPaper("$$\n" + String(decoding: data, as: UTF8.self) + "\n$$", size: 19)
            } else if !result.output.isEmpty {
                OutputText(text: result.readerOutput)
            }
            if let check = result.comparison {
                HStack {
                    Badge(check.matched ? "Matched" : "Different", check.matched ? .jade : .rust)
                    Text("Expected \(check.condition) · observed \(check.observed)").font(.callout.monospaced()).textSelection(.enabled)
                }
            }
            if showDiagnostics, !result.diagnostics.isEmpty {
                OutputText(text: result.diagnostics, warning: true)
            }
            ForEach(result.files.keys.sorted().filter { ["png", "jpg", "jpeg"].contains(($0 as NSString).pathExtension.lowercased()) }, id: \.self) { name in
                if let digest = result.files[name] { ImageArtifact(name: name, digest: digest) }
            }
            HStack {
                if result.action == "Calculation" {
                    Button("Explain steps") {
                        desk.askAbout(item.ref, "Explain the steps and assumptions in this calculation.\n\n" + result.source, mode: .teach)
                    }
                } else {
                    Button("Discuss") { desk.askAbout(item.reference(quote: result.output.clipped(1800))) }
                }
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
            if let hash = result.files["work.tex"] ?? result.files["value.tex"], let bytes = try? desk.library?.vault.data(hash) {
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
                Text(mathLabel: item.title).serif(24)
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
