import Foundation

private final class PlanSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct PlanModel: Decodable, Identifiable, Equatable, Sendable {
    var id: String { slug }
    let slug: String
    let display_name: String
    let visibility: String
    var profile: MathProfile? { MathProfile.allCases.first { $0.model == id } }
    var label: String {
        guard let profile else { return display_name }
        return display_name + " · " + profile.effort
    }
    var menuLabel: String {
        guard let profile else { return display_name }
        return profile.rawValue + " · " + label
    }
    static func initial(_ models: [Self]) -> Self? {
        models.first { $0.profile == .balanced } ?? models.first { $0.profile == .light } ?? models.first
    }
}

struct PlanService: Sendable {
    let fetch: @Sendable (URLRequest) async throws -> Data
    let stream: @Sendable (URLRequest, @escaping @Sendable (String) async -> Void) async throws -> PlanAnswer

    private static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 70
        configuration.timeoutIntervalForResource = 420
        return URLSession(configuration: configuration, delegate: PlanSessionDelegate(), delegateQueue: nil)
    }

    static func check(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw PlanError.unavailable }
        switch http.statusCode {
        case 200..<300: break
        case 400 where response.url?.host == "auth.openai.com", 401: throw PlanError.credentials
        case 400, 404: throw PlanError.model
        case 403: throw PlanError.permission
        case 413: throw PlanError.large
        case 429: throw PlanError.limit
        default: throw PlanError.unavailable
        }
    }

    static let live = Self(fetch: { request in
        let session = session()
        defer { session.invalidateAndCancel() }
        do {
            let (data, response) = try await session.data(for: request)
            try check(response)
            guard data.count < 4_000_000 else { throw PlanError.unavailable }
            return data
        } catch let error as PlanError { throw error }
        catch { try Task.checkCancellation(); throw PlanError.unavailable }
    }, stream: { request, preview in
        let session = session()
        defer { session.invalidateAndCancel() }
        var reader = PlanStream()
        do {
            let (bytes, response) = try await session.bytes(for: request)
            try check(response)
            for try await line in bytes.lines {
                try Task.checkCancellation()
                if let answer = try reader.read(line) { return answer }
                if let partial = reader.preview() { await preview(partial) }
            }
        } catch let error as PlanError { throw error }
        catch { try Task.checkCancellation(); throw PlanError.interrupted }
        throw PlanError.interrupted
    })

    func authorize(_ attempt: PlanAuthorization, grant: PlanAuthorization.Grant, now: Date = Date()) async throws -> PlanRegistration {
        let response = try await fetch(attempt.exchange(grant))
        guard let value = try? JSONDecoder().decode(PlanGrantResponse.self, from: response) else { throw PlanError.credentials }
        let tokens = try value.tokens(now: now)
        guard let token = tokens.identity else { throw PlanError.identity }
        let profile = try await verify(token, client: grant.client, nonce: attempt.nonce, returning: attempt.prior?.subject, now: now)
        return PlanRegistration(id: grant.client, subject: profile.subject, email: profile.email, tokens: tokens,
                                selection: attempt.prior?.selection)
    }

    func renew(_ account: PlanRegistration, now: Date = Date()) async throws -> PlanRegistration {
        let data = try await fetch(PlanAuthorization.renew(account))
        guard let reply = try? JSONDecoder().decode(PlanGrantResponse.self, from: data) else { throw PlanError.credentials }
        let tokens = try reply.tokens(now: now, prior: account.tokens)
        var result = account
        if let token = reply.id_token {
            let subject = try await verify(token, client: account.id, nonce: nil, returning: account.subject, now: now)
            result.email = subject.email ?? result.email
        }
        result.tokens = tokens
        return result
    }

    private func verify(_ token: String, client: String, nonce: String?, returning: String?, now: Date) async throws -> PlanIdentity {
        let data = try await fetch(URLRequest(url: URL(string: PlanAuthorization.issuer + "/.well-known/jwks.json")!))
        guard let keys = try? JSONDecoder().decode(PlanIdentity.KeySet.self, from: data) else { throw PlanError.identity }
        return try PlanIdentity.verify(token, keys: keys, client: client, nonce: nonce, returning: returning, now: now)
    }

    func end(_ account: PlanRegistration) async throws {
        var request = try PlanAuthorization.revoke(account)
        request.timeoutInterval = 7
        for retry in 0...2 {
            do { _ = try await fetch(request); return }
            catch PlanError.unavailable where retry < 2 {
                try await Task.sleep(for: .milliseconds(250 << retry))
            }
        }
    }

    func models(_ token: String) async throws -> [PlanModel] {
        var request = URLRequest(url: URL(string: PlanAuthorization.resource + "/models")!)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let data = try await fetch(request)
        struct Catalog: Decodable {
            struct Entry: Decodable {
                let slug: String?
                let display_name: String?
                let visibility: String?
            }
            let models: [Entry]
        }
        guard let catalog = try? JSONDecoder().decode(Catalog.self, from: data) else { throw PlanError.model }
        var seen = Set<String>()
        let models = catalog.models.compactMap { entry -> PlanModel? in
            guard entry.visibility == "list", let slug = entry.slug?.nonempty, let name = entry.display_name?.nonempty,
                  seen.insert(slug).inserted else { return nil }
            return PlanModel(slug: slug, display_name: name, visibility: "list")
        }
        guard !models.isEmpty else { throw PlanError.model }
        return models
    }
}
