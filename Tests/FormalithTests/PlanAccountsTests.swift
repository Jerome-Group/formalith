import Foundation
import XCTest
@testable import Formalith

// Only the external endpoints are simulated. The callback, signed identity, account store and request
// selection all use the application path.
@MainActor private final class PlanServer {
    private let issuer: TestIssuer
    private var attempts = [String: String]()
    private var refresh = [String: String]()
    private(set) var revoked = [String]()
    private(set) var renewed = [String]()
    private(set) var hosts = Set<String>()
    private(set) var sent = 0
    var limited = false
    var omitNameOnHiddenModel = false
    var pause: (@MainActor () async throws -> Void)?

    init() throws { issuer = try TestIssuer() }

    var endpoints: PlanService {
        PlanService(fetch: { try await self.fetch($0) }, stream: { request, preview in
            try await self.respond(request)
        })
    }

    private func fields(_ raw: String) throws -> [String: String] {
        let query = try XCTUnwrap(URLComponents(string: raw)?.queryItems)
        return Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value ?? "") })
    }

    func page(_ url: URL, _ cancel: @escaping @Sendable () -> Void) throws {
        let params = try fields(url.absoluteString)
        hosts.insert(try XCTUnwrap(params["ext_agent_host_id"]))
        let client = params["client_id"] == PlanAuthorization.register ?
            "oaiapp_test\(attempts.count)" : try XCTUnwrap(params["client_id"])
        attempts[client] = try XCTUnwrap(params["nonce"])
        let base = try XCTUnwrap(params["redirect_uri"])
        let state = try XCTUnwrap(params["state"])
        let callback = try XCTUnwrap(URL(string: base + "?code=accepted&client_id=" + client + "&state=" + state))
        Task {
            do { _ = try await URLSession.shared.data(from: callback) }
            catch { cancel() }
        }
    }

    private func fetch(_ request: URLRequest) async throws -> Data {
        let url = try XCTUnwrap(request.url)
        switch url.lastPathComponent {
        case "jwks.json": return issuer.jwks
        case "models":
            let header = try XCTUnwrap(request.value(forHTTPHeaderField: "Authorization"))
            XCTAssertTrue(refresh.keys.contains { header == "Bearer active-" + $0 })
            var hidden = ["slug": "private", "visibility": "hide"]
            if !omitNameOnHiddenModel { hidden["display_name"] = "Unavailable" }
            return try JSONSerialization.data(withJSONObject: ["models": [
                hidden, ["slug": "first", "visibility": "list", "display_name": "First"],
                ["slug": "gpt-6-luna", "visibility": "list", "display_name": "Luna"]
            ]])
        default: break
        }
        let params = try fields("?" + String(decoding: XCTUnwrap(request.httpBody), as: UTF8.self))
        let client = try XCTUnwrap(params["client_id"])
        if url.lastPathComponent == "revoke" {
            XCTAssertEqual(params["token"], refresh.removeValue(forKey: client))
            revoked.append(client)
            return Data()
        }
        XCTAssertEqual(url.lastPathComponent, "token")
        let new = UUID().uuidString
        var result: [String: Any] = ["token_type": "Bearer", "refresh_token": new, "expires_in": 3600,
                                     "access_token": "active-" + client]
        if params["grant_type"] == "authorization_code" {
            result["expires_in"] = 1
            result["id_token"] = try issuer.token(client: client, nonce: XCTUnwrap(attempts[client]), user: client)
            result["scope"] = "resource.invoke chatgpt.tokens.use.direct"
        } else {
            XCTAssertEqual(params["refresh_token"], refresh[client])
            XCTAssertEqual(params["resource"], PlanAuthorization.resource)
            XCTAssertNil(params["scope"])
            renewed.append(client)
        }
        refresh[client] = new
        return try JSONSerialization.data(withJSONObject: result)
    }

    private func respond(_ request: URLRequest) async throws -> PlanAnswer {
        sent += 1
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer active-oaiapp_test0")
        try await pause?()
        if limited { throw PlanError.limit }
        return PlanAnswer(text: "Done", model: "first", usage: nil)
    }
}

final class PlanAccountsTests: XCTestCase {
    @MainActor func testRenewalIsolationSignOutAndSameEmailRegistrations() async throws {
        let server = try PlanServer()
        let store = DeviceStore.memory()
        let first = ChatGPTPlan(store: store, service: server.endpoints)
        try await first.connect(returning: nil, browser: server.page)
        let a = try XCTUnwrap(first.current?.id)
        XCTAssertEqual(first.selectedModel?.id, "gpt-6-luna")
        XCTAssertTrue(first.showWelcome)
        try first.acknowledge()
        let firstLabel = first.currentLabel
        try first.select(model: XCTUnwrap(first.models.first))
        try await first.connect(returning: nil, browser: server.page)
        let b = try XCTUnwrap(first.current?.id)
        let secondLabel = first.currentLabel
        XCTAssertNotEqual(firstLabel, secondLabel)
        XCTAssertEqual(first.label(first.accounts[0]), firstLabel)
        XCTAssertFalse(first.showWelcome)
        XCTAssertEqual(server.renewed, [a, b])
        let restored = ChatGPTPlan(store: store, service: server.endpoints)
        try restored.restore()
        XCTAssertEqual(restored.current?.id, b)
        XCTAssertEqual(restored.currentLabel, secondLabel)
        XCTAssertTrue(restored.models.isEmpty)
        try await restored.select(account: a)
        let model = try XCTUnwrap(restored.selectedModel)
        XCTAssertEqual(model.id, "first")
        let prompt = PlanPrompt(question: "What is an orbit?", mode: .teach)
        do {
            _ = try await restored.answer(prompt, account: b, model: model) { _ in }
            XCTFail("A question crossed accounts")
        } catch { XCTAssertEqual(error as? PlanError, .credentials) }
        XCTAssertEqual(server.sent, 0)
        server.pause = {
            do { try await restored.select(account: b); XCTFail("Changed accounts during a request") }
            catch { XCTAssertEqual(restored.current?.id, a) }
        }
        server.limited = true
        do {
            _ = try await restored.answer(prompt, account: a, model: model) { _ in }
            XCTFail("Missing plan limit")
        } catch { XCTAssertEqual(error as? PlanError, .limit) }
        XCTAssertTrue(restored.limitReached)
        server.limited = false
        let result = try await restored.answer(prompt, account: a, model: model) { _ in }
        XCTAssertEqual(result.text, "Done")
        XCTAssertFalse(restored.limitReached)
        server.pause = nil
        try await restored.signOut(a)
        XCTAssertFalse(restored.connected)
        XCTAssertEqual(server.revoked, [a])
        try await restored.connect(returning: a, browser: server.page)
        XCTAssertEqual(server.hosts.count, 1)
        XCTAssertEqual(restored.currentLabel, firstLabel)
        XCTAssertEqual(restored.selectedModel, model)
        XCTAssertEqual(server.renewed, [a, b, a])
        try await restored.signOut(a)
        try restored.forget(a)
        try await restored.select(account: b)
        XCTAssertEqual(restored.currentLabel, secondLabel)
        XCTAssertEqual(restored.accounts.count, 1)
        XCTAssertThrowsError(try restored.forget(b))
    }

    @MainActor func testOnlyUsableAndVisibleModelsAppear() async throws {
        let server = try PlanServer()
        server.omitNameOnHiddenModel = true
        let plan = ChatGPTPlan(store: .memory(), service: server.endpoints)
        try await plan.connect(returning: nil, browser: server.page)
        XCTAssertEqual(plan.models.map(\.display_name), ["First", "Luna"])
    }
}
