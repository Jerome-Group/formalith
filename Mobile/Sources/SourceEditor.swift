import SwiftUI
import UIKit

/// The keyboard bar and a physical Tab key use exactly the same local completion.
struct SourceEditor: UIViewRepresentable {
    @Binding var text: String
    let language: String
    var names = SourceCompletion.Names()
    var label = "Source code"
    @AppStorage("editor.local") private var local = true

    init(text: Binding<String>, language: String, names: SourceCompletion.Names = .init(), label: String = "Source code") {
        _text = text
        self.language = language
        self.names = names
        self.label = label
    }

    func makeUIView(context: Context) -> SourceInput {
        let view = SourceInput()
        view.backgroundColor = .clear
        view.font = UIFontMetrics.default.scaledFont(for: .monospacedSystemFont(ofSize: 15, weight: .regular))
        view.adjustsFontForContentSizeCategory = true
        view.autocapitalizationType = .none
        view.autocorrectionType = .no
        view.spellCheckingType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.isFindInteractionEnabled = true
        view.delegate = context.coordinator
        view.installKeys()
        return view
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func updateUIView(_ view: SourceInput, context: Context) {
        context.coordinator.owner = self
        view.accessibilityLabel = label
        view.language = language
        view.names = names
        view.enabled = local
        if view.markedTextRange == nil, view.text != text {
            view.text = text
            view.selectedRange = NSRange(location: 0, length: 0)
        }
        view.refresh()
    }

    @MainActor final class Coordinator: NSObject, UITextViewDelegate {
        var owner: SourceEditor
        init(_ owner: SourceEditor) { self.owner = owner }

        func textViewDidChange(_ textView: UITextView) {
            owner.text = textView.text
            (textView as? SourceInput)?.refresh()
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            (textView as? SourceInput)?.refresh()
        }
    }
}

final class SourceInput: UITextView {
    var language = ""
    var names = SourceCompletion.Names()
    var enabled = true
    private let completion = UIBarButtonItem()
    private let extra = UIBarButtonItem()
    private(set) var suffix: String?

    func installKeys() {
        let keys = UIToolbar()
        keys.sizeToFit()
        let indent = UIBarButtonItem(title: "⇥", primaryAction: UIAction { [weak self] _ in self?.tab() })
        indent.accessibilityLabel = "Complete or indent"
        extra.primaryAction = UIAction { [weak self] _ in
            if let self, let text = extra.title { insertText(text) }
        }
        completion.primaryAction = UIAction { [weak self] _ in self?.accept() }
        let done = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.resignFirstResponder() })
        keys.items = [indent, extra, .flexibleSpace(), completion, .flexibleSpace(), done]
        inputAccessoryView = keys
        refresh()
    }

    private var candidate: String? {
        guard enabled, selectedRange.length == 0, markedTextRange == nil else { return nil }
        return SourceCompletion(language: language, text: text ?? "", offset: selectedRange.location, names: names)?.suffix
    }

    func refresh() {
        suffix = candidate
        extra.title = ["tex", "ltx", "md", "bib"].contains(language) ? "\\" : language == "lean" ? "→" : ":"
        completion.title = suffix.map { "⇥ " + $0.clipped(24) } ?? " "
        completion.accessibilityLabel = suffix.map { "Insert " + $0 }
        completion.isEnabled = suffix != nil
    }

    @discardableResult
    func accept() -> Bool {
        guard let suffix, candidate == suffix else { refresh(); return false }
        insertText(suffix)
        refresh()
        return true
    }

    @objc private func tab() {
        guard markedTextRange == nil else { return }
        if !accept() { insertText("    ") }
    }

    override var keyCommands: [UIKeyCommand]? {
        let command = UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(tab))
        command.wantsPriorityOverSystemBehavior = suffix != nil
        return [command] + (super.keyCommands ?? [])
    }
}

struct NotebookFields: View {
    @Binding var source: String
    @State private var index = 0
    @State private var raw = false
    @State private var failure: String?

    var body: some View {
        Toggle("Edit raw notebook JSON", isOn: $raw)
        if let notebook = try? NotebookDocument(source), !raw {
            if !notebook.cells.isEmpty {
                Picker("Cell", selection: $index) {
                    ForEach(notebook.cells.indices, id: \.self) { row in
                        let type = NotebookDocument.type(notebook.cells[row]) ?? .raw
                        Text("\(row + 1) · \(type.rawValue.capitalized)").tag(row)
                    }
                }
                if notebook.cells.indices.contains(index), let type = NotebookDocument.type(notebook.cells[index]) {
                    let row = index
                    let value = Binding<String>(get: {
                        guard let current = try? NotebookDocument(source), current.cells.indices.contains(row) else { return "" }
                        return NotebookDocument.lines(current.cells[row]["source"]) ?? ""
                    }, set: { value in
                        update { $0.update(row, source: value, type: type) }
                    })
                    SourceEditor(text: value, language: notebook.language(at: row), label: "Cell \(row + 1)")
                        .frame(minHeight: 205).id(row)
                }
            }
            Menu("Add cell", systemImage: "plus") {
                ForEach(NotebookDocument.CellType.allCases, id: \.self) { type in
                    Button(type.rawValue.capitalized) {
                        let next = notebook.cells.count
                        update { $0.insert(type, at: next) }
                        index = next
                    }
                }
            }
            Text("Editing a cell clears its saved output and the results below it.")
                .font(.footnote).foregroundStyle(.secondary)
        } else {
            SourceEditor(text: $source, language: "json", label: "Notebook JSON").frame(minHeight: 275)
        }
        if let failure { Text(failure).foregroundStyle(.red) }
    }

    private func update(_ edit: (inout NotebookDocument) -> Void) {
        do {
            var notebook = try NotebookDocument(source)
            edit(&notebook)
            source = String(decoding: try notebook.data(), as: UTF8.self)
            failure = nil
        } catch { failure = error.localizedDescription }
    }
}
