import Foundation
import Providers
import SwiftUI

struct ModelPick: Codable, Equatable, Sendable {
    var model: String?
    var effort: String?

    func effective(in catalog: [ProviderModel], route: ProviderRoute) -> Self {
        guard route == .codexChatGPT else { return self }
        if catalog.isEmpty, model == nil {
            let preferred = ProviderChoice.codexPreference
            return ModelPick(model: preferred.model, effort: effort ?? preferred.effort)
        }
        if let choice = try? ProviderChoice.codex(in: catalog, model: model, effort: effort) {
            return ModelPick(model: choice.model.id, effort: choice.effort)
        }
        return self
    }

    var label: String {
        [model ?? "Account default", effort].compactMap { $0 }.joined(separator: " · ")
    }
}

struct ModelSettings {
    enum Scope: String { case chat = "Chat", project = "Project", goal = "Goal", device = "Device" }
    var workspace: UUID
    var route: ProviderRoute
    var defaults = UserDefaults.standard

    private func key(_ id: UUID) -> String {
        let account = switch route {
        case .codexChatGPT: "codex"
        case .openAICompatible(let endpoint): "api." + Data(endpoint.baseURL.absoluteString.utf8).base64EncodedString()
        }
        return "model.\(workspace).\(id).\(account)"
    }

    func read(_ id: UUID?) -> ModelPick? {
        guard let id, let data = defaults.data(forKey: key(id)) else { return nil }
        return try? Codec.decode(ModelPick.self, data)
    }

    func write(_ pick: ModelPick?, for id: UUID) throws {
        guard let pick, pick.model?.nonempty != nil else {
            defaults.removeObject(forKey: key(id))
            return
        }
        defaults.set(try Codec.encode(pick), forKey: key(id))
    }

    func resolve(_ options: AgentOptions, chat: UUID?, project: UUID?, goal: UUID?) -> (pick: ModelPick, scope: Scope) {
        if let pick = read(chat) { return (pick, .chat) }
        if let pick = read(project) { return (pick, .project) }
        if let pick = read(goal) { return (pick, .goal) }
        return (options.main, .device)
    }
}

extension AgentOptions {
    var main: ModelPick {
        get {
            if route == .codexChatGPT && model == nil {
                var pick = profile.choice
                if let effort { pick.effort = effort }
                return pick
            }
            return ModelPick(model: model, effort: effort)
        }
        set { model = newValue.model; effort = newValue.effort }
    }

    var suggestions: ModelPick {
        ModelPick(model: suggestionsModel ?? model, effort: suggestionEffort)
    }

    func forWriting(_ defaults: UserDefaults = .standard) -> Self {
        guard route == .codexChatGPT else { return self }
        var settings = self
        settings.suggestionsModel = defaults.string(forKey: "editor.model")?.nonempty ?? MathProfile.routine.model
        settings.suggestionEffort = (defaults.string(forKey: "editor.effort") ?? "low").nonempty
        return settings
    }

    mutating func overrideSuggestions(model: String?, effort: String?) {
        if let model { suggestionsModel = model }
        if model != nil || effort != nil { suggestionEffort = effort }
    }

    mutating func applyModels(workspace: UUID, chat: UUID?, project: UUID?, goal: UUID?,
                              model: String? = nil, effort: String? = nil) {
        let settings = ModelSettings(workspace: workspace, route: route)
        main = settings.resolve(self, chat: chat, project: project, goal: goal).pick
        explicitRequest = model != nil || effort != nil
        if let model { main = ModelPick(model: model, effort: effort) }
        else if let effort { self.effort = effort }
    }
}

@MainActor
final class AccountModels: ObservableObject {
    static let shared = AccountModels()
    @Published private(set) var catalog: ProviderCatalog?
    @Published private(set) var loading = false
    @Published private(set) var failure: String?
    @Published private(set) var route: ProviderRoute?
    private var request: Task<Void, Never>?
    private var ticket = UUID()
    private var lastAttempt = Date.distantPast

    func refresh(force: Bool = false, settling: Bool = false) {
        guard !Desk.reviewingWindow || Desk.reviewingCodex else { return }
        let next = AgentOptions.load().route
        if route == next, !force, loading || -lastAttempt.timeIntervalSinceNow < 90 { return }
        request?.cancel()
        ticket = UUID()
        if route != next || settling { catalog = nil }
        route = next
        lastAttempt = Date()
        loading = true
        failure = nil
        request = Task { [ticket] in
            do {
                if settling { try await Task.sleep(for: .seconds(1)) }
                try Task.checkCancellation()
                let response = try await ProviderClient(codexExecutable: Device.codex).catalog(for: next)
                guard ticket == self.ticket else { return }
                guard next == AgentOptions.load().route else { refresh(); return }
                catalog = response
            } catch {
                guard ticket == self.ticket else { return }
                catalog = nil
                failure = error.localizedDescription
            }
            if ticket == self.ticket { loading = false }
        }
    }
}

extension Desk {
    var modelProject: UUID? {
        let item = attachment.flatMap { state.current[$0.record] } ?? selected
        return item?.record.content.project == nil ? nil : item?.id
    }

    var modelGoal: UUID? { goal ?? chat?.record.goals.first }

    func modelChat() throws -> UUID {
        if let chat, chat.record.belongs(to: goal) { return chat.id }
        if let pending = pendingCourseChat {
            guard let item = selected,
                  let target = try CourseDiscussion.practice(item, goal: goal, in: state),
                  target.record.id == pending.id else {
                throw Problem.message("The course chat changed. Reopen this exercise before sending.")
            }
            let saved = try target.existing ?? add(target.record, navigate: false)
            activeChat = saved.id
            pendingCourseChat = nil
            return saved.id
        }
        let expand = starting
        let item = try add(Record.make(kind: .conversation, title: "New chat", goal: goal), navigate: false)
        activeChat = item.id
        if expand { visit(.item(item.id)) }
        return item.id
    }
}
