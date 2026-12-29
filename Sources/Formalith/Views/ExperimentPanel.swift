import SwiftUI

struct ExperimentPanel: View {
    @EnvironmentObject var desk: Desk
    @Environment(\.dismiss) private var dismiss
    @Binding var project: Project
    @State private var value = Experiment()
    @State private var parameters = "{}"
    @State private var problem = ""
    @State private var initial: FileValue?
    @State private var ready = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SheetTop("Experiment inputs")
            Text("Saved as \(Experiment.filename) beside your code. Read it from your script to set parameters, precision and any random seed.")
                .foregroundStyle(.secondary)
            LabeledText("Question", $value.question, "What does this experiment test?", lines: 2)
            LabeledText("Assumptions", $value.assumptions, "Domain, conventions and limits", lines: 2)
            LabeledText("Parameters as JSON · string values", $parameters, #"{"degree":"4"}"#, lines: 2).font(.body.monospaced())
            HStack {
                LabeledText("Precision", $value.precision, "e.g. 80 bits")
                LabeledText("Seed", $value.seed, "Optional")
            }
            HStack {
                LabeledText("Expected final line", $value.expected, "Optional")
                LabeledText("Absolute tolerance", $value.tolerance, "Blank for exact text")
            }
            Text("Checks the last printed line after a successful run. A match applies to this observation only.").font(.caption)
            if !problem.isEmpty { Text(problem).foregroundStyle(Color.rust) }
            HStack {
                Button("Copy Python reader") { copyString("import json\nwith open('formalith-input.json') as f:\n    settings = json.load(f)\nparams = settings['parameters']\n") }
                Spacer()
                Button("Save inputs") { save() }.keyboardShortcut(.defaultAction).disabled(!ready)
            }
        }.sheetSurface(600).onAppear {
            do {
                initial = project.files[Experiment.filename]
                value = try Experiment.read(project) ?? Experiment()
                parameters = String(decoding: try Codec.encode(value.parameters, pretty: true), as: UTF8.self)
                ready = true
            } catch { problem = error.localizedDescription }
        }
    }

    private func save() {
        do {
            guard project.files[Experiment.filename] == initial else {
                throw Problem.message("The input file changed. Reopen the panel to edit the latest version.")
            }
            guard let parsed = try? Codec.decode([String: String].self, parameters.utf8Data) else {
                throw Problem.message("Write parameters as a JSON object with string keys and values.")
            }
            value.parameters = parsed
            try value.validate()
            let text = try Codec.encode(value, pretty: true)
            project.files[Experiment.filename] = .text(String(decoding: text, as: UTF8.self))
            try desk.flush()
            dismiss()
        } catch { problem = error.localizedDescription }
    }
}

struct SuppliedRunPanel: View {
    @EnvironmentObject var desk: Desk
    let project: Project
    @State private var manifest: RunBundle?
    @State private var failure = ""
    @State private var changed: [String] = []
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SheetTop("Supplied run")
            if let manifest {
                Text("Reported by the sender · \(manifest.action) · \(manifest.status.rawValue)").fontWeight(.medium)
                Text("The imported files matched the supplied hashes. The program has not been run by importing it. Inspect code and data before executing.").foregroundStyle(.secondary)
                if manifest.omittedInputs > 0 { Text("\(manifest.omittedInputs) inputs were omitted.").foregroundStyle(Color.rust) }
                if !changed.isEmpty { Text("Changed inputs · " + changed.joined(separator: ", ")).foregroundStyle(Color.rust) }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        OutputText(text: manifest.environment)
                        if !manifest.output.isEmpty { OutputText(text: manifest.output) }
                        if !manifest.diagnostics.isEmpty { OutputText(text: manifest.diagnostics, warning: true) }
                        ForEach((project.suppliedRun ?? [:]).keys.sorted(), id: \.self) { name in
                            if let hash = project.suppliedRun?[name], name != RunBundle.filename {
                                if ["png", "jpeg", "jpg"].contains((name as NSString).pathExtension) {
                                    ImageArtifact(name: name, digest: hash)
                                }
                                HStack {
                                    Text(name).lineLimit(2)
                                    Spacer()
                                    Button("Save…") { save(name, hash) }
                                }
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).tableSurface()
                }.frame(height: 315)
            }
            if !failure.isEmpty { Text(failure).foregroundStyle(Color.rust) }
        }.sheetSurface(650).task {
            do {
                guard let digest = project.suppliedRun?[RunBundle.filename], let library = desk.library else { return }
                let report = try Codec.decode(RunBundle.self, library.vault.data(digest))
                let inputs = report.hashes.filter { $0.key.hasPrefix("inputs/") }
                let actual = try library.files(project).mapValues(\.digest)
                let names = Set(inputs.keys.map { String($0.dropFirst(7)) }).union(actual.keys)
                changed = names.filter { inputs["inputs/" + $0] != actual[$0] }.sorted()
                manifest = report
            } catch { failure = error.localizedDescription }
        }
    }
    private func save(_ name: String, _ hash: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (name as NSString).lastPathComponent
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        desk.attempt { try desk.store().vault.data(hash).write(to: destination, options: .atomic) }
    }
}
