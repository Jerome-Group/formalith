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
    @EnvironmentObject private var desk: Desk
    @ObservedObject private var account = AccountModels.shared
    @State private var revision = 0
    @State private var details = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        if let workspace = desk.library?.id {
            let options = AgentOptions.load()
            let settings = ModelSettings(workspace: workspace, route: options.route)
            let resolved = settings.resolve(options, chat: desk.chat?.id, project: desk.modelProject, goal: desk.modelGoal)
            let catalog = options.route == account.route ? account.catalog : nil
            let models = catalog?.models ?? []
            let pick = resolved.pick.effective(in: models, route: options.route)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    ModelControls(label: "Chat", choice: pick, models: models) { choice in
                        desk.attempt {
                            try settings.write(choice, for: desk.modelChat())
                            revision += 1
                        }
                    }.menuStyle(.borderlessButton).fixedSize().id(revision)
                    Spacer(minLength: 0)
                    Button { details.toggle() } label: {
                        Label(resolved.scope.rawValue, systemImage: "slider.horizontal.3")
                    }.buttonStyle(.plain).help("Model defaults").accessibilityLabel("Model defaults").accessibilityValue(resolved.scope.rawValue)
                        .popover(isPresented: $details) {
                            defaults(settings, models: models, options: options).id(revision)
                        }
                    Glyph("Usage", "chart.bar") { desk.panel = .usage(desk.activeChat) }
                }
                HStack(spacing: 6) {
                    if options.route == .codexChatGPT {
                        if let windows = catalog?.limits, !windows.isEmpty {
                            VStack(alignment: .leading, spacing: 3) {
                                ForEach(windows.indices, id: \.self) { i in
                                    Text(windows[i].summary).lineLimit(1).minimumScaleFactor(0.85)
                                }
                            }
                        } else {
                            Text(account.loading ? "Checking account…" : "Codex quota unavailable")
                        }
                    } else {
                        Text("Paid API · quota unavailable").foregroundStyle(Color.rust)
                    }
                    Spacer(minLength: 0)
                    Button { account.refresh(force: true) } label: {
                        Image(systemName: "arrow.clockwise")
                    }.disabled(account.loading).buttonStyle(.plain).help("Refresh quota").accessibilityLabel("Refresh quota")
                }.foregroundStyle(.secondary)
                ChatCosts()
            }.font(.caption).controlSize(.small).padding(.horizontal, 14).padding(.bottom, 7)
                .onAppear { account.refresh() }
                .onChange(of: phase) { _, phase in if phase == .active { account.refresh() } }
                .onReceive(Timer.publish(every: 300, on: .main, in: .common).autoconnect()) { _ in
                    if phase == .active { account.refresh() }
                }
        }
    }

    private func defaults(_ settings: ModelSettings, models: [ProviderModel], options: AgentOptions) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Model defaults").font(.headline)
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
        }.padding(16).frame(width: 340)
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
