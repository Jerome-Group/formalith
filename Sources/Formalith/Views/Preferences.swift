import SwiftUI
import Providers
import Engines

struct Preferences: View {
    @EnvironmentObject var desk: Desk
    @State private var category = "Agent"
    @AppStorage("agent.access") private var access = AgentOptions.Access.full.rawValue
    @AppStorage("agent.review") private var review = false
    @AppStorage("agent.drafts") private var drafts = false
    @AppStorage("agent.merge") private var merge = false
    @AppStorage("agent.instructions") private var instructions = ""
    @AppStorage("note.font") private var size = TextSize.note
    @AppStorage("agent.font") private var chatSize = TextSize.conversation
    @AppStorage("interface.font") private var interfaceSize = TextSize.interface
    @AppStorage("editor.font") private var codeSize = TextSize.editor
    @AppStorage("editor.wrap") private var wrap = true
    @AppStorage("citation.alerts") private var alerts = "Review only"
    @AppStorage("tex.auto") private var auto = true
    @AppStorage("editor.preview") private var suggestions = false
    @State private var refresh = 0

    var body: some View {
        PaperScroll(maxWidth: 725) {
            HStack {
                Text("Settings").serif(28)
                Spacer()
                Button("Done") { if desk.backStack.isEmpty { desk.visit(.home) } else { desk.back() } }
            }
            Picker("Category", selection: $category) {
                ForEach(["Agent", "Editor", "Layout", "Tools", "Workspace", "About"], id: \.self) { Text($0) }
            }.pickerStyle(.segmented).labelsHidden()
            switch category {
            case "Agent": agent
            case "Editor": editor
            case "Layout": LayoutPreferences()
            case "Tools": tools
            case "Workspace":
                if desk.library != nil { WorkspaceDetails().frame(minHeight: 520) }
                else { Text("Open a workspace to inspect its location and identity.") }
            default: about
            }
        }
    }

    private var agent: some View {
        Group {
            ProviderSettings()
            Divider()
            SectionTitle("Changes and permissions")
            Toggle("Review every suggested edit before applying", isOn: $review)
            Toggle("Review guided study drafts before filing", isOn: $drafts).disabled(review)
            Toggle("Offer agent assistance for unresolved sync conflicts", isOn: $merge)
            Text("Conflict assistance sends the versions you select when you ask for a merge. Your edit review policy applies. Without review, a successful merge becomes the current version automatically.")
                .font(.callout).foregroundStyle(.secondary)
            Picker("Default workspace access", selection: $access) {
                ForEach(AgentOptions.Access.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
            }.onChange(of: access) { _, value in desk.access = AgentOptions.Access(rawValue: value) ?? .scoped }
            Text("Full access covers this workspace only. Scoped access asks before expanding the current context. Exclusions and review choices always apply. Running code needs permission. Enable public literature search separately for each request.")
                .font(.callout).foregroundStyle(.secondary)
            LabeledText("Instructions for every agent on this Mac", $instructions, "Teaching preferences, notation or working style", lines: 3)
        }
    }

    private var editor: some View {
        Group {
            HStack {
                SectionTitle("Text on this Mac")
                Spacer()
                Button("Restore sizes") {
                    interfaceSize = TextSize.interface
                    chatSize = TextSize.conversation
                    codeSize = TextSize.editor
                    size = TextSize.note
                }
            }
            HStack { Text("Interface"); Slider(value: $interfaceSize, in: 11...16, step: 1); Text("\(Int(interfaceSize)) pt").monospacedDigit() }
            HStack { Text("Conversation"); Slider(value: $chatSize, in: 11...22, step: 1); Text("\(Int(chatSize)) pt").monospacedDigit() }
            MathPaper(#"The left coset $aH$ contains all products $ah$ with $h \in H$."#, size: chatSize)
            Divider()
            SectionTitle("Mathematical notes")
            HStack { Text("Text size"); Slider(value: $size, in: 12...28, step: 1); Text("\(Int(size)) pt").monospacedDigit() }
            MathPaper(#"For a group $G$ and $H \trianglelefteq G$, $(aH)(bH)=(ab)H$."#, size: size, reading: true).tableSurface()
            Divider()
            SectionTitle("Code and manuscripts")
            HStack { Text("Source size"); Slider(value: $codeSize, in: 10...24, step: 1); Text("\(Int(codeSize)) pt").monospacedDigit() }
            Toggle("Wrap long lines", isOn: $wrap)
            Toggle("Rebuild LaTeX after editing a manuscript I’ve built in this session", isOn: $auto)
            Picker("Citation alerts", selection: $alerts) {
                ForEach(["Every change", "Review only", "None"], id: \.self) { Text($0) }
            }.pickerStyle(.segmented)
            Text("Unchanged bibliography entries for the same source update automatically. Review keeps uncertain matches even with alerts off. The original cited edition stays in history.").font(.callout).foregroundStyle(.secondary)
            Toggle("Request inline suggestions after a pause in a trusted editor", isOn: $suggestions)
            Text("Automatic suggestions send the surrounding text to your selected provider. An API account may charge for each request. Review and insert each suggestion explicitly.").font(.callout).foregroundStyle(.secondary)
        }
    }

    private var tools: some View {
        Group {
            Text("Choose executables installed on this Mac. Changes apply on the next run.").foregroundStyle(.secondary)
            let paths = Device.installed
            ForEach(["codex", "latexmk", "synctex", "python3", "sage", "lake", "leanProject", "formalith-search"], id: \.self) { key in
                let name = key == "leanProject" ? "Lean project with Mathlib" : key
                let path = key == "leanProject" ? Device.leanProject.path : (paths[key] ?? "Unavailable")
                HStack {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(name).fontWeight(.medium)
                        Text(path).font(.caption.monospaced()).textSelection(.enabled).foregroundStyle(path == "Unavailable" ? Color.rust : .secondary)
                    }
                    Spacer()
                    if key != "synctex" {
                        Button("Choose…") { choose(key) }
                        if Device.option("tool." + key) != nil { Button("Reset") { set(key, url: nil) } }
                    }
                }.id("\(refresh)-\(key)")
                Divider()
            }
            let installer = Device.assets.appendingPathComponent("install-tools")
            if FileManager.default.isExecutableFile(atPath: installer.path) {
                ToolInstaller(installer: installer)
            }
        }
    }

    private func choose(_ key: String) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = key == "leanProject"
        panel.canChooseFiles = key != "leanProject"
        panel.prompt = "Use for " + key
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if key == "leanProject" || FileManager.default.isExecutableFile(atPath: url.path) {
            set(key, url: url)
        } else { desk.report(Problem.message("Select an executable file.")) }
    }

    private func set(_ key: String, url: URL?) {
        UserDefaults.standard.set(url?.path, forKey: "tool." + key)
        refresh += 1
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 12) {
            Brand(size: 48)
            Text("Formalith").serif(28)
            Text("\(Device.version) · \(Device.build.shortDigest)").font(.callout.monospaced()).textSelection(.enabled)
            Link("Source and documentation", destination: URL(string: "https://github.com/Jerome-Group/formalith")!)
            Text(MSCCatalog.attribution)
            Button("View third-party notices") { NSWorkspace.shared.open(Device.assets.appendingPathComponent("Notices")) }
            Button("Add the worked example") { desk.addExample() }.disabled(desk.library == nil)
        }
    }
}

private struct ProviderSettings: View {
    @EnvironmentObject var desk: Desk
    @AppStorage("agent.useAPI") private var api = false
    @AppStorage("agent.endpoint") private var address = "https://api.openai.com/v1"
    @AppStorage("agent.model") private var model = ""
    @AppStorage("agent.apiModel") private var apiModel = ""
    @AppStorage("agent.suggestions") private var suggestions = ""
    @AppStorage("agent.apiSuggestions") private var apiSuggestions = ""
    @AppStorage("agent.suggestionEffort") private var suggestionEffort = "low"
    @AppStorage("agent.effort") private var effort = ""
    @State private var secret = ""
    @State private var status = ""
    @State private var loading = false
    @State private var models: [ProviderModel] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Provider on this Mac")
            Picker("Account", selection: $api) {
                Text("Codex CLI · ChatGPT login").tag(false)
                Text("API key · separate billing").tag(true)
            }.pickerStyle(.radioGroup)
            if api {
                LabeledText("OpenAI-compatible HTTPS base URL", $address)
                SecureField("API key for this endpoint", text: $secret).field()
                HStack {
                    Button("Save to Keychain") { updateKey(remove: false) }.disabled(secret.isEmpty)
                    Button("Remove saved key") { updateKey(remove: true) }
                }
                Text("This route sends selected material to the endpoint above. API usage can incur charges. The saved key stays in this Mac’s Keychain.").font(.callout).foregroundStyle(Color.rust)
            } else {
                Text("Uses your Codex CLI login and available models. If sign-in fails or your usage runs out, Formalith stops without switching to a paid key.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                LabeledText("Main model", api ? $apiModel : $model, api ? "Model ID" : "Account default")
                if !models.isEmpty {
                    Menu("Choose") {
                        ForEach(models, id: \.id) { entry in Button(entry.displayName) {
                            if api { apiModel = entry.id } else { model = entry.id; effort = "" }
                        } }
                    }.fixedSize()
                }
            }
            if !api {
                let advertised = models.first { $0.id == model || (model.isEmpty && $0.isDefault) }
                Picker("Reasoning effort", selection: $effort) {
                    Text("Model default").tag("")
                    ForEach(advertised?.efforts ?? ["low", "medium", "high", "xhigh"], id: \.self) { Text($0) }
                }
            }
            HStack {
                LabeledText("Suggestion model", api ? $apiSuggestions : $suggestions, "Use main model")
                if !models.isEmpty {
                    Menu("Choose") {
                        ForEach(models, id: \.id) { entry in
                            Button(entry.displayName) {
                                if api { apiSuggestions = entry.id }
                                else { suggestions = entry.id; suggestionEffort = entry.efforts.first ?? "" }
                            }
                        }
                    }.fixedSize()
                }
            }
            if !api {
                let picked = suggestions.isEmpty ? model : suggestions
                let entry = models.first { $0.id == picked || (picked.isEmpty && $0.isDefault) }
                Picker("Suggestion effort", selection: $suggestionEffort) {
                    Text("Model default").tag("")
                    ForEach(entry?.efforts ?? ["low", "medium", "high", "xhigh"], id: \.self) { Text($0) }
                }
            }
            Text("Suggestions use a short excerpt from this file or note section, without chat history or tools. A 15-second timeout limits the wait. Insert each suggestion explicitly.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Check account and list models") { load() }.disabled(loading)
                if loading { ProgressView().controlSize(.small) }
            }
            if !status.isEmpty { Text(status).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) }
        }.onChange(of: api) { _, _ in reset() }.onChange(of: address) { _, _ in reset() }
    }

    private func reset() { secret = ""; models = []; status = "" }
    private func updateKey(remove: Bool) {
        desk.attempt {
            guard case .openAICompatible(let endpoint) = AgentOptions.load().route else { return }
            if remove { try ProviderKeychain().remove(for: endpoint) }
            else { try ProviderKeychain().save(secret, for: endpoint) }
            secret = ""
            status = remove ? "Removed the key for this endpoint." : "Saved the key for this endpoint."
        }
    }
    private func load() {
        loading = true
        let route = AgentOptions.load().route
        Task {
            defer { loading = false }
            do {
                let entries = try await ProviderClient(codexExecutable: Device.codex).models(for: route)
                guard AgentOptions.load().route == route else { return }
                models = entries
                status = "\(entries.count) advertised models. Execution is confirmed on each successful turn."
            } catch { status = error.localizedDescription }
        }
    }
}

private struct ToolInstaller: View {
    let installer: URL
    @EnvironmentObject private var desk: Desk
    @State private var tool = ManagedTool.python
    @State private var confirm = false

    private func label(_ tool: ManagedTool) -> String {
        switch tool {
        case .python: return "Python and Jupyter"
        case .sage: return "SageMath"
        case .lean: return "Lean and Mathlib"
        case .tex: return "TeX and SyncTeX"
        case .all: return "All four toolsets"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Local tool setup").subhead()
            Text("Install just what you need. A full setup uses about 16 GB plus temporary downloads. Code and installed tools stay outside your workspaces.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Picker("Tools", selection: $tool) {
                    ForEach(ManagedTool.allCases, id: \.self) { item in Text(label(item)).tag(item) }
                }.labelsHidden().disabled(desk.installation != nil)
                if let id = desk.installation {
                    ProgressView().controlSize(.small)
                    Button("Stop") { desk.jobs.first { $0.id == id }?.cancel() }
                } else {
                    Button("Install…") { confirm = true }.buttonStyle(.borderedProminent)
                }
            }
            if !desk.installationMessage.isEmpty {
                Text(verbatim: desk.installationMessage).font(.caption.monospaced()).lineLimit(5).textSelection(.enabled)
            }
            HStack {
                Button("Show installer") { NSWorkspace.shared.activateFileViewerSelecting([installer]) }
                Button("Copy Terminal command") {
                    copyString("'" + installer.path.replacingOccurrences(of: "'", with: "'\\''") + "' " + tool.rawValue)
                }
            }
        }
        .confirmationDialog("Install \(label(tool))?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Download and install") { run(tool) }
        } message: {
            Text("This will download packages and run their installers under your account. No administrator password is needed. Existing path overrides take priority until reset.")
        }
    }

    private func run(_ choice: ManagedTool) {
        guard desk.installation == nil else { return }
        let id = UUID()
        let label = "Set up \(label(choice))"
        let start = Date()
        desk.installation = id
        desk.installationMessage = label
        let task = Task { @MainActor [desk, installer] in
            defer { desk.jobs.removeAll { $0.id == id }; desk.installation = nil }
            do {
                let outcome = try await choice.install(using: installer) { line in
                    Task { @MainActor in if desk.installation == id { desk.installationMessage = line } }
                }
                let log = (outcome.standardOutput + "\n" + outcome.standardError).trimmed
                switch outcome.outcome {
                case .exited(0): desk.installationMessage = "Ready · \(Int(Date().timeIntervalSince(start)))s"
                case .cancelled: desk.installationMessage = "Stopped. Run setup again to resume."
                default:
                    desk.installationMessage = "Setup failed · " + String(log.suffix(460))
                    desk.panel = .inspect("Tool installation", String(log.suffix(12000)))
                }
            } catch { desk.installationMessage = error.localizedDescription }
        }
        desk.jobs.append(Job(id: id, label: label, record: nil, cancel: { task.cancel() }))
    }
}
