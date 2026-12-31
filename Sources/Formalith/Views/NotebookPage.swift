import SwiftUI

struct NotebookPage: View {
    @EnvironmentObject var desk: Desk
    @Binding var value: String
    let record: UUID
    let path: String
    let automatic: Bool
    var run: ResultRecord?
    var working: Bool
    var execute: (Int?, String) -> Void
    @State private var editor: Int?
    @State private var current: NotebookDocument?
    @State private var output: NotebookDocument?
    @State private var kernel = ""
    @StateObject private var cursor = EditorCursor()

    var body: some View {
        VStack(spacing: 0) {
            if let notebook = current {
                HStack {
                    Text("Kernel").subhead()
                    TextField("python3", text: $kernel).frame(maxWidth: 133).textFieldStyle(.roundedBorder)
                        .onSubmit { if let kernel = kernel.nonempty { mutate { $0.setKernel(kernel) } } }
                    if kernel != notebook.kernel {
                        Button("Set") { if let kernel = kernel.nonempty { mutate { $0.setKernel(kernel) } } }
                    }
                    Spacer()
                    Menu("Add cell") {
                        ForEach(NotebookDocument.CellType.allCases, id: \.self) { kind in
                            Button(kind.rawValue.capitalized) { insert(kind, at: (editor.map { $0 + 1 }) ?? notebook.cells.count) }
                        }
                    }.fixedSize()
                    Button("Run all") { execute(nil, kernel) }.disabled(working)
                }.padding(10).background(Color.margin)
                Divider()
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            Text("Runs start a clean local kernel. Running through a cell replays the earlier code in order.")
                                .font(.caption).foregroundStyle(.secondary)
                            ForEach(notebook.cells.indices, id: \.self) { index in
                                cell(notebook, index: index).id(index)
                            }
                            HStack {
                                Button("Add code") { insert(.code, at: notebook.cells.count) }
                                Button("Add Markdown") { insert(.markdown, at: notebook.cells.count) }
                            }
                        }.padding(16)
                    }.onChange(of: editor) { _, index in if let index { reader.scrollTo(index, anchor: .center) } }
                }
            } else { Empty("Unable to decode this notebook", "Use Source to repair the nbformat 4 document.", symbol: "exclamationmark.triangle") }
        }
        .onDisappear { cursor.assistance.dismiss() }
        .onChange(of: editor) { _, _ in cursor.assistance.dismiss() }
        .onChange(of: automatic) { _, enabled in if !enabled { cursor.assistance.dismiss() } }
        .onChange(of: value, initial: true) { _, raw in
            current = try? NotebookDocument(raw)
            if let notebook = current { kernel = notebook.kernel }
        }
        .task(id: run?.files["output.ipynb"]) {
            output = nil
            guard let hash = run?.files["output.ipynb"], let library = desk.library else { return }
            do {
                let bytes = try await Task.detached { try library.vault.data(hash) }.value
                try Task.checkCancellation()
                output = try NotebookDocument(String(decoding: bytes, as: UTF8.self))
            } catch { desk.report(error) }
        }
    }

    private func cell(_ notebook: NotebookDocument, index: Int) -> some View {
        let item = notebook.cells[index]
        let type = NotebookDocument.type(item) ?? .code
        let source = NotebookDocument.lines(item["source"]) ?? ""
        let receipt = output.flatMap { $0.cells.indices.contains(index) ? $0.cells[index] : nil }
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 4) {
                Text("[\(index + 1)]").font(.caption.monospaced()).foregroundStyle(.secondary)
                Menu(type.rawValue.capitalized) {
                    ForEach(NotebookDocument.CellType.allCases, id: \.self) { kind in
                        Button(kind.rawValue.capitalized) { mutate { $0.update(index, source: source, type: kind) } }
                    }
                }.fixedSize().menuStyle(.borderlessButton)
                Spacer(minLength: 0)
                Glyph("Move up", "arrow.up") { move(index, by: -1) }.disabled(index == 0)
                Glyph("Move down", "arrow.down") { move(index, by: 1) }.disabled(index + 1 == notebook.cells.count)
                Glyph("Delete cell", "trash") { editor = nil; mutate { $0.remove(index) } }
                if editor == index {
                    Glyph("Suggest in this cell · ⌥⌘Return", "text.badge.plus") {
                        cursor.assistance.request(record, desk: desk, cursor: cursor, file: path, cell: index)
                    }
                }
                Glyph("Edit cell", "pencil", active: editor == index) { editor = editor == index ? nil : index }
                    .reviewControl("edit-cell-\(index + 1)")
                if type == .code {
                    Glyph("Run through", "play.fill") { execute(index, kernel) }.disabled(working)
                }
            }
            if editor == index {
                EditorSurface(value: Binding(get: { source }, set: { next in mutate { $0.update(index, source: next, type: type) } }),
                              cursor: cursor, positionKey: String(index), language: notebook.language(at: index),
                              onTyping: {
                                  if automatic {
                                      cursor.assistance.request(record, desk: desk, cursor: cursor, file: path, cell: index, automatic: true)
                                  }
                              }, onSuggest: {
                                  cursor.assistance.suggestOrInsert(record, desk: desk, cursor: cursor, file: path, cell: index)
                              }, onRun: { execute(index, kernel) })
                    .frame(height: CGFloat(max(115, min(420, (source.components(separatedBy: "\n").count + 3) * 20))))
                    .background(Color.margin).id(index)
                InsertionBar(cursor)
            } else if type == .markdown {
                MathPaper(source.nonempty ?? "_Empty Markdown cell_", size: 14, reading: true).onTapGesture(count: 2) { editor = index }
            } else {
                Text(verbatim: source.nonempty ?? "Double-click to edit").font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10).background(Color.margin, in: RoundedRectangle(cornerRadius: 5))
                    .onTapGesture(count: 2) { editor = index }
            }
            if type == .code {
                if receipt == nil, let outputs = item["outputs"] as? [Any], !outputs.isEmpty { Badge("Saved output", .lake) }
                NotebookOutput(cell: receipt ?? item)
            }
        }.tableSurface(11)
    }

    private func move(_ index: Int, by shift: Int) {
        editor = nil
        mutate { $0.move(index, by: shift) }
        editor = index + shift
    }
    private func insert(_ kind: NotebookDocument.CellType, at index: Int) {
        mutate { $0.insert(kind, at: index) }
        editor = index
    }
    private func mutate(_ edit: (inout NotebookDocument) -> Void) {
        guard var notebook = current else { return }
        edit(&notebook)
        desk.attempt {
            value = String(decoding: try notebook.data(), as: UTF8.self)
            current = notebook
        }
    }
}

struct NotebookOutput: View {
    typealias Fields = NotebookDocument.Fields
    let cell: Fields
    var showInput = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if showInput, let source = NotebookDocument.lines(cell["source"]) {
                if NotebookDocument.type(cell) == .markdown { MathPaper(source) }
                else { OutputText(text: source) }
            }
            if let outputs = cell["outputs"] as? [Fields] {
                ForEach(outputs.indices, id: \.self) { index in display(outputs[index]) }
            }
        }
    }

    @ViewBuilder private func display(_ output: Fields) -> some View {
        if let text = NotebookDocument.lines(output["text"]) {
            OutputText(text: text, warning: output["name"] as? String == "stderr")
        } else if let traceback = output["traceback"] as? [String] {
            let lines = traceback.joined(separator: "\n").replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
            OutputText(text: lines, warning: true)
        } else if let data = output["data"] as? Fields {
            if let bytes = NotebookDocument.lines(data["image/png"] ?? data["image/jpeg"]),
               let image = Data(base64Encoded: bytes, options: .ignoreUnknownCharacters).flatMap(NSImage.init(data:)) {
                Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 425)
            } else if let math = NotebookDocument.lines(data["text/latex"] ?? data["text/markdown"]) {
                MathPaper(math, size: 16)
            } else if let text = NotebookDocument.lines(data["text/plain"]) {
                OutputText(text: text)
            } else {
                Text("Rich output preserved in the notebook file.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
