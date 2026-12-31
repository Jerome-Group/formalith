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
            if desk.library != nil {
                Button("Connect iPhone or iPad…") { desk.panel = .nearby }
            }
            Divider()
            SectionTitle("Changes and permissions")
            Toggle("Review every suggested edit before applying", isOn: $review)
            Toggle("Review guided study drafts before filing", isOn: $drafts).disabled(review)
            Toggle("Offer agent assistance for unresolved sync conflicts", isOn: $merge)
            Text("Asking sends the conflicting text and title. Without directions you get a draft for review. With directions, a clear merge saves automatically unless edit review is on.")
                .font(.callout).foregroundStyle(.secondary)
            Picker("Default workspace access", selection: $access) {
                ForEach(AgentOptions.Access.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
            }.onChange(of: access) { _, value in desk.access = AgentOptions.Access(rawValue: value) ?? .scoped }
            Text("Full access covers this workspace only. Scoped access asks before expanding the current context. Exclusions and review choices always apply. Running code needs permission. Enable public literature search separately for each request.")
                .font(.callout).foregroundStyle(.secondary)
            LabeledText("Workspace chat instructions", $instructions, "Notation, pace or working style for chats on this Mac", lines: 3)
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
    @AppStorage(MathProfile.key) private var profile = MathProfile.balanced
    @AppStorage("agent.model") private var model = ""
    @AppStorage("agent.apiModel") private var apiModel = ""
    @AppStorage("agent.suggestions") private var suggestions = ""
    @AppStorage("agent.apiSuggestions") private var apiSuggestions = ""
    @AppStorage("agent.suggestionEffort") private var suggestionEffort = "low"
    @AppStorage("agent.effort") private var effort = ""
    @AppStorage("editor.model") private var writing = ""
    @AppStorage("editor.effort") private var writingEffort = "low"
    @State private var secret = ""
    @State private var status = ""
    @ObservedObject private var account = AccountModels.shared
    @AppStorage("composer.preview") private var predictions = false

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
            let route = AgentOptions.load().route
            let models = route == account.route ? account.catalog?.models ?? [] : []
            if !api {
                MathProfilePicker(profile: $profile, pinned: model.nonempty != nil || effort.nonempty != nil)
                Text("Profiles choose the mathematical model.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            let main = AgentOptions.load().main
            let preview = ModelPick(model: api ? apiSuggestions.nonempty ?? apiModel.nonempty : suggestions.nonempty ?? MathProfile.routine.model,
                                    effort: api ? nil : suggestionEffort.nonempty)
            HStack {
                Text("Main").frame(width: 95, alignment: .leading)
                ModelControls(label: "Main", choice: main.effective(in: models, route: route), models: models) { pick in
                    if api { apiModel = pick.model ?? "" }
                    else { model = pick.model ?? ""; effort = pick.effort ?? "" }
                }
                Button("Reset") {
                    if api { apiModel = "" } else { model = ""; effort = "" }
                }.accessibilityLabel("Reset main")
            }
            HStack {
                Text(api ? "Suggestions" : "Chat drafts").frame(width: 95, alignment: .leading)
                ModelControls(label: "Suggestion", choice: preview.effective(in: models, route: route), models: models) { pick in
                    if api { apiSuggestions = pick.model ?? "" }
                    else { suggestions = pick.model ?? ""; suggestionEffort = pick.effort ?? "" }
                }
                Button("Reset") {
                    if api { apiSuggestions = "" } else { suggestions = ""; suggestionEffort = "low" }
                }.accessibilityLabel("Reset suggestions")
            }
            if api {
                Text("API suggestions inherit the main API model until you choose one. This endpoint does not advertise reasoning levels.")
                DisclosureGroup("Enter API model IDs") {
                    LabeledText("Main", $apiModel, "Model ID")
                    LabeledText("Suggestions", $apiSuggestions, "Use main model")
                }
            } else {
                HStack {
                    Text("Writing").frame(width: 95, alignment: .leading)
                    let pick = ModelPick(model: writing.nonempty ?? MathProfile.routine.model, effort: writingEffort.nonempty)
                    ModelControls(label: "Writing", choice: pick.effective(in: models, route: route), models: models) {
                        writing = $0.model ?? ""
                        writingEffort = $0.effort ?? ""
                    }
                    Button("Reset") { writing = ""; writingEffort = "low" }.accessibilityLabel("Reset writing")
                }
                Text("Reset Main to follow the profile. A model pinned to a chat takes priority over its project, then its goal and this Mac. Draft refinements and writing completions have separate defaults.")
                Toggle("Refine draft suggestions with Codex after a pause", isOn: $predictions)
                Text("By default, chat suggestions stay on this Mac. Refinement sends the draft, mode and up to two relevant titles. Hint requests stay local until you send them. Suggestions never run tools.")
            }
            HStack {
                Button("Refresh models") { account.refresh(force: true) }
                if desk.library != nil { Button("Usage") { desk.panel = .usage(nil) } }
                if account.loading { ProgressView().controlSize(.small) }
                else if !models.isEmpty { Text("\(models.count) models available").foregroundStyle(.secondary) }
            }
            if let failure = account.failure { Text(failure).foregroundStyle(Color.rust).textSelection(.enabled) }
            if !status.isEmpty { Text(status).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) }
        }.onAppear { account.refresh() }
            .onChange(of: api) { _, _ in reset() }.onChange(of: address) { _, _ in reset() }
    }

    private func reset() { secret = ""; status = ""; account.refresh(force: true, settling: true) }
    private func updateKey(remove: Bool) {
        desk.attempt {
            guard case .openAICompatible(let endpoint) = AgentOptions.load().route else { return }
            if remove { try ProviderKeychain().remove(for: endpoint) }
            else { try ProviderKeychain().save(secret, for: endpoint) }
            secret = ""
            account.refresh(force: true)
            status = remove ? "Removed the key for this endpoint." : "Saved the key for this endpoint."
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
