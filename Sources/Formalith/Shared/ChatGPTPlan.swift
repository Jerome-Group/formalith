import Foundation
import Observation

@MainActor @Observable
final class ChatGPTPlan {
    static let usage = URL(string: "https://chatgpt.com/settings/usage")!

    private struct Connections: Codable {
        var host = UUID()
        var accounts = [PlanRegistration]()
        var selected: String?
        var welcomed = false
        var nextOrdinal = 1
    }

    private let store: DeviceStore
    private let service: PlanService
    private var saved = Connections()
    private(set) var models = [PlanModel]()
    private(set) var working = false
    private(set) var showWelcome = false
    private(set) var limitReached = false
    private(set) var restored = false

    init(store: DeviceStore, service: PlanService = .live) {
        self.store = store
        self.service = service
    }

    var accounts: [PlanRegistration] { saved.accounts }
    var current: PlanRegistration? { accounts.first { $0.id == saved.selected } }
    var connected: Bool { current?.tokens != nil }
    var selectedModel: PlanModel? { models.first { $0.id == current?.selection } }
    var currentLabel: String { current.map(label) ?? "No account" }

    func label(_ account: PlanRegistration) -> String {
        let number = account.ordinal ?? 1
        if let email = account.email?.nonempty {
            return number == 1 ? email : "\(email) · \(number)"
        }
        return "ChatGPT account \(number)"
    }

    func restore() throws {
        guard !restored else { return }
        if let value = try store.read(Connections.self) { saved = value }
        restored = true
    }

    private func commit(_ update: (inout Connections) -> Void) throws {
        var next = saved
        update(&next)
        try store.save(next)
        saved = next
    }

    private func begin() throws {
        try restore()
        guard !working else { throw Problem.message("Wait for the current ChatGPT request to finish.") }
        working = true
    }

    private func keep(_ account: PlanRegistration) throws {
        try commit { next in
            var entry = account
            if let index = next.accounts.firstIndex(where: { $0.id == account.id }) {
                entry.ordinal = next.accounts[index].ordinal
                next.accounts[index] = entry
            } else {
                entry.ordinal = next.nextOrdinal
                next.nextOrdinal += 1
                next.accounts.append(entry)
            }
            next.selected = account.id
        }
    }

    func connect(returning: String?, received: () -> Void = {}, browser: PlanCallback.Browser) async throws {
        try begin()
        defer { working = false }
        let prior = accounts.first { $0.id == returning }
        guard returning == nil || prior != nil else { throw PlanError.credentials }
        // Persist the installation ID even when the first authorization is interrupted.
        try store.save(saved)
        let (attempt, grant) = try await PlanCallback().receive(host: saved.host, prior: prior, open: browser)
        received()
        guard returning != nil || !accounts.contains(where: { $0.id == grant.client }) else { throw PlanError.identity }
        let account = try await service.authorize(attempt, grant: grant)
        try Task.checkCancellation()
        try keep(account)
        models = []
        limitReached = false
        showWelcome = !saved.welcomed
        try await loadModels()
    }

    func acknowledge() throws {
        try commit { $0.welcomed = true }
        showWelcome = false
    }

    func select(account id: String) async throws {
        try begin()
        defer { working = false }
        guard accounts.contains(where: { $0.id == id && $0.tokens != nil }) else { throw PlanError.credentials }
        try commit { $0.selected = id }
        models = []
        limitReached = false
        try await loadModels()
    }

    func select(model: PlanModel) throws {
        guard !working, var account = current, models.contains(model) else { throw PlanError.model }
        account.selection = model.id
        try keep(account)
    }

    func refresh() async throws {
        try begin()
        defer { working = false }
        try await loadModels()
    }

    private func loadModels() async throws {
        let session = try await access()
        let available = try await service.models(session)
        try Task.checkCancellation()
        guard var account = current else { throw PlanError.credentials }
        if account.selection == nil {
            account.selection = PlanModel.initial(available)?.id
            try keep(account)
        }
        models = available
    }

    private func access() async throws -> String {
        guard let account = current, let tokens = account.tokens else { throw PlanError.credentials }
        if tokens.expires.timeIntervalSinceNow > 120 { return tokens.access }
        // Every operation holds the same gate until the replacement refresh token is persisted.
        let renewed = try await service.renew(account)
        try keep(renewed)
        guard let access = renewed.tokens?.access else { throw PlanError.credentials }
        return access
    }

    func answer(_ prompt: PlanPrompt, account: String, model: PlanModel,
                preview: @escaping @Sendable (String) async -> Void) async throws -> PlanAnswer {
        try begin()
        defer { working = false }
        guard account == saved.selected, selectedModel == model else { throw PlanError.credentials }
        do {
            let token = try await access()
            let request = try await Task.detached(priority: .userInitiated) {
                try prompt.request(model: model, token: token)
            }.value
            try Task.checkCancellation()
            let answer = try await service.stream(request, preview)
            try Task.checkCancellation()
            limitReached = false
            return answer
        } catch PlanError.limit {
            limitReached = true
            throw PlanError.limit
        }
    }

    func signOut(_ id: String) async throws {
        try begin()
        defer { working = false }
        guard var account = accounts.first(where: { $0.id == id }) else { return }
        var pending = false
        if account.tokens != nil {
            do { try await service.end(account) }
            catch { pending = true }
        }
        account.tokens = nil
        try commit { next in
            if let index = next.accounts.firstIndex(where: { $0.id == id }) { next.accounts[index] = account }
            if next.selected == id { next.selected = nil }
        }
        if saved.selected == nil {
            models = []
            limitReached = false
            showWelcome = false
        }
        if pending { throw Problem.message("Signed out here. Remote revocation wasn’t confirmed. Disconnect Formalith in ChatGPT settings.") }
    }

    #if DEBUG && targetEnvironment(simulator)
    static func sample() -> ChatGPTPlan {
        let offline = PlanService(fetch: { _ in throw PlanError.unavailable }, stream: { request, _ in
            guard let body = request.httpBody, let json = try JSONSerialization.jsonObject(with: body) as? [String: Any],
                  json["store"] as? Bool == false, json["stream"] as? Bool == true else { throw PlanError.interrupted }
            if ProcessInfo.processInfo.arguments.contains("--formalith-check-host") {
                guard let messages = json["input"] as? [[String: Any]],
                      let parts = messages.last?["content"] as? [[String: String]],
                      parts.filter({ $0["type"] == "input_image" }).count == 2 else { throw PlanError.interrupted }
            }
            var stream = PlanStream()
            let event = #"data: {"type":"response.completed","response":{"status":"completed","model":"sample","output":[{"role":"assistant","type":"message","phase":"final_answer","content":[{"type":"output_text","text":"There are six unordered pairs."}]}],"usage":{"input_tokens":4,"output_tokens":6,"total_tokens":10}}}"#
            guard let result = try stream.read(event) else { throw PlanError.interrupted }
            return result
        })
        let demo = ChatGPTPlan(store: .memory(), service: offline)
        demo.models = [PlanModel(slug: "sample", display_name: "Sample model", visibility: "list")]
        demo.saved.selected = "sample"
        demo.saved.welcomed = true
        demo.saved.accounts = [
            PlanRegistration(id: "sample", subject: "sample", email: "reader@example.org",
                             tokens: .init(access: "fixture", refresh: "fixture", identity: nil, expires: .distantFuture),
                             selection: "sample", ordinal: 1)
        ]
        return demo
    }
    #endif

    func forget(_ id: String) throws {
        guard !working, accounts.first(where: { $0.id == id })?.tokens == nil else { throw PlanError.credentials }
        try commit { $0.accounts.removeAll { $0.id == id } }
    }
}
