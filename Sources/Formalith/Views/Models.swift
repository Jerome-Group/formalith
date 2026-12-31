import SwiftUI
import Providers

struct ModelControls: View {
    let label: String
    let choice: ModelPick
    let models: [ProviderModel]
    let change: (ModelPick) -> Void
    var body: some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(models, id: \.id) { entry in
                    Button { change(ModelPick(model: entry.id, effort: entry.defaultEffort)) } label: {
                        if choice.model == entry.id { Label(entry.displayName, systemImage: "checkmark") }
                        else { Text(entry.displayName) }
                    }
                }
            } label: {
                Text(choice.model ?? "Select API model").lineLimit(1).truncationMode(.middle)
            }.disabled(models.isEmpty).accessibilityLabel(label + " model").accessibilityValue(choice.model ?? "Choose").help("Choose model")
            if let model = models.first(where: { $0.id == choice.model }), !model.efforts.isEmpty {
                Menu {
                    ForEach(model.efforts, id: \.self) { value in
                        Button { change(ModelPick(model: model.id, effort: value)) } label: {
                            if choice.effort == value { Label(value, systemImage: "checkmark") }
                            else { Text(value) }
                        }
                    }
                } label: {
                    Text(choice.effort ?? "Default")
                }.fixedSize().accessibilityLabel(label + " effort").accessibilityValue(choice.effort ?? "Default").help("Reasoning effort")
            }
            if !models.isEmpty, let name = choice.model,
               !models.contains(where: { $0.id == name && (choice.effort == nil || $0.efforts.contains(choice.effort ?? "")) }) {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.rust)
                    .accessibilityLabel("Unavailable choice").help("Unavailable choice")
            }
        }
    }
}

extension ProviderCatalog.Window {
    var period: String {
        switch minutes {
        case 10080: "Week"
        case 1440: "Day"
        case let n? where n % 60 == 0: "\(n / 60)h"
        case let n?: "\(n)m"
        default: "Account"
        }
    }

    var summary: String {
        let when = reset?.formatted(.dateTime.month(.abbreviated).day().hour().minute()) ?? "unavailable"
        return "\(period) · \(remainingPercent)% left · reset \(when)"
    }
}

struct MathProfilePicker: View {
    @Binding var profile: MathProfile
    let pinned: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Math profile").fontWeight(.medium)
            Picker("Math profile", selection: $profile) {
                ForEach(MathProfile.allCases, id: \.self) { value in
                    Text(value.rawValue).tag(value)
                }
            }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 375)
            Text(profile.detail + (pinned ? " Your pinned model takes priority." : ""))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct ChatModels: View {
    let compact: Bool
    @EnvironmentObject private var desk: Desk
    @ObservedObject private var account = AccountModels.shared
    @AppStorage(MathProfile.key) private var profile = MathProfile.balanced
    @AppStorage("agent.model") private var deviceModel = ""
    @AppStorage("agent.effort") private var deviceEffort = ""
    @State private var revision = 0
    @State private var details = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        if desk.connectedSpace != nil {
            let answer = desk.activeChat.flatMap { desk.answering[$0] }
            let chore = desk.nextContext.chore != nil && answer == nil
            if let execution = answer?.execution {
                Text(execution.label).font(.callout).foregroundStyle(Theme.secondary)
            } else if chore, desk.link.model != nil {
                Text(MathProfile.routine.label).font(.callout).foregroundStyle(Theme.secondary)
            } else {
                HostModelMenu(link: desk.link).font(.callout).menuStyle(.borderlessButton)
            }
        } else if let workspace = desk.library?.id {
            let options = AgentOptions.load()
            let settings = ModelSettings(workspace: workspace, route: options.route)
            let resolved = settings.resolve(options, chat: desk.chat?.id, project: desk.modelProject, goal: desk.modelGoal)
            let catalog = options.route == account.route ? account.catalog : nil
            let models = catalog?.models ?? []
            let answer = desk.activeChat.flatMap { desk.answering[$0] }
            let chore = options.route == .codexChatGPT && answer == nil ? desk.nextContext.chore : nil
            let selected = answer?.requested ?? (chore == nil ? resolved.pick : MathProfile.routine)
            let pick = answer?.execution ?? selected.effective(in: models, route: options.route)
            let preferred = answer?.execution == nil && selected.model == nil && models.isEmpty && options.route == .codexChatGPT
            let inline = !compact && !models.isEmpty && answer == nil && chore == nil
            HStack(spacing: 6) {
                if inline {
                    ModelControls(label: "Chat", choice: pick, models: models) { choice in
                        desk.attempt {
                            try settings.write(choice, for: desk.modelChat())
                            revision += 1
                        }
                    }
                    .menuStyle(.borderlessButton).tint(Theme.ink).id(revision).frame(maxWidth: 242)
                }
                Button { details.toggle() } label: {
                    HStack(spacing: 5) {
                        if !inline {
                            if let chore, !compact {
                                Text(chore == .filing ? "Filing" : "Settings").foregroundStyle(.secondary)
                            }
                            Text(pick.model ?? "Select API model")
                                .lineLimit(2).truncationMode(.middle).fontWeight(.medium).layoutPriority(1)
                            if let effort = pick.effort {
                                Text(effort).foregroundStyle(.secondary).fixedSize()
                            }
                            if preferred {
                                Text("preferred").font(.caption).foregroundStyle(.secondary).fixedSize()
                            }
                        }
                        Image(systemName: "slider.horizontal.3").foregroundStyle(.secondary)
                    }.frame(minHeight: 25).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .help(preferred ? "Preferred until Codex confirms available models. Your account default applies if unavailable." : pick.label)
                    .accessibilityLabel("Model and reasoning effort").accessibilityValue(pick.label)
                    .reviewControl("composer-model", value: pick.label)
                    .popover(isPresented: $details) {
                        defaults(settings, models: models, options: options).id(revision)
                    }
                if !compact, let limit = catalog?.limits.first {
                    Button("\(limit.period) \(limit.remainingPercent)%") { details = true }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help(limit.summary).fixedSize()
                }
            }
            .font(.callout).controlSize(.small)
                .onAppear { account.refresh() }
                .onChange(of: phase) { _, phase in if phase == .active { account.refresh() } }
                .onReceive(Timer.publish(every: 300, on: .main, in: .common).autoconnect()) { _ in
                    if phase == .active { account.refresh() }
                }
        }
    }

    private func defaults(_ settings: ModelSettings, models: [ProviderModel], options: AgentOptions) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Model defaults").font(.headline)
                Spacer()
                Glyph("Refresh account", "arrow.clockwise") { account.refresh(force: true) }.disabled(account.loading)
            }
            if options.route == .codexChatGPT {
                let pinned = settings.resolve(options, chat: desk.chat?.id, project: desk.modelProject, goal: desk.modelGoal).scope != .device
                MathProfilePicker(profile: $profile, pinned: pinned || deviceModel.nonempty != nil || deviceEffort.nonempty != nil)
                Text("This sets the default for math on this Mac. Simple filing and settings requests use Luna low in every profile.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if options.route == .codexChatGPT && models.isEmpty && options.main.model == nil {
                Text("Your Mac prefers \(ProviderChoice.codexPreference.model) at \(ProviderChoice.codexPreference.effort) effort. If unavailable, Codex uses your account default.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let limits = account.catalog?.limits, !limits.isEmpty, options.route == account.route {
                ForEach(limits.indices, id: \.self) { i in Text(limits[i].summary).font(.caption) }
            } else {
                Text(account.loading ? "Checking account…" : "Quota unavailable").font(.caption)
            }
            if desk.chat == nil, !models.isEmpty {
                ModelControls(label: "Next chat", choice: settings.resolve(options, chat: nil, project: desk.modelProject,
                        goal: desk.modelGoal).pick.effective(in: models, route: options.route), models: models) { pick in
                    desk.attempt { try settings.write(pick, for: desk.modelChat()); revision += 1 }
                }
            }
            ChatCosts()
            Text("This chat takes priority over the attached project, then its goal and this Mac.")
                .font(.callout).foregroundStyle(.secondary)
            if let chat = desk.chat { row("Chat", chat, settings, models, options) }
            if let project = desk.modelProject, let item = desk.state.current[project] { row("Project", item, settings, models, options) }
            if let goal = desk.modelGoal, let item = desk.state.current[goal] { row("Goal", item, settings, models, options) }
            Divider()
            Text("Device · " + options.main.effective(in: models, route: options.route).label)
            if let failure = account.failure { Text(failure).font(.caption).foregroundStyle(Color.rust) }
            if let date = account.catalog?.observed {
                Text("Last checked \(date.formatted())").font(.caption).foregroundStyle(.secondary)
            }
            Button("Account settings") { details = false; desk.visit(.settings) }
        }.padding(16).frame(width: 380)
    }

    private func row(_ label: String, _ item: Saved, _ settings: ModelSettings, _ models: [ProviderModel],
                     _ options: AgentOptions) -> some View {
        let choice = settings.read(item.id)
        let inherited = settings.resolve(options, chat: nil, project: item.kind == .conversation ? desk.modelProject : nil,
                                         goal: item.kind == .goal ? nil : desk.modelGoal)
        return VStack(alignment: .leading, spacing: 4) {
            Text("\(label) · \(item.title)").lineLimit(1).fontWeight(.medium)
            HStack {
                ModelControls(label: label, choice: (choice ?? inherited.pick).effective(in: models, route: settings.route),
                              models: models) { pick in
                    desk.attempt { try settings.write(pick, for: item.id); revision += 1 }
                }
                if choice != nil {
                    Button("Reset") { desk.attempt { try settings.write(nil, for: item.id); revision += 1 } }
                        .accessibilityLabel("Reset " + label.lowercased())
                }
            }
            if choice == nil { Text("From " + inherited.scope.rawValue.lowercased()).font(.caption).foregroundStyle(.secondary) }
        }
    }
}
