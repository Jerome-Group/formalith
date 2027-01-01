import CryptoKit
import Foundation
import Security

enum PlanError: LocalizedError, Equatable {
    case callback, declined, credentials, permission, identity, unavailable, limit, interrupted, large, model

    var errorDescription: String? {
        switch self {
        case .callback: "Sign-in didn’t return to this device. Restart sign-in and leave Formalith open."
        case .declined: "Sign-in cancelled. Your device and saved work are unchanged."
        case .credentials: "Sign in with ChatGPT again to continue on this device."
        case .permission: "ChatGPT plan use isn’t enabled for this connection. Sign in and allow plan use, or use your Mac."
        case .identity: "Couldn’t verify this account. Sign in again with the account you selected."
        case .unavailable: "Can’t reach ChatGPT. Check your connection and try again. Your Mac connection is separate."
        case .limit: "You’ve reached a ChatGPT usage limit. Check plan and app limits before trying again."
        case .interrupted: "The answer didn’t finish. Your question is saved. No partial answer was added."
        case .large: "This request is too large. Select fewer pages, shorten the passage or remove the drawing."
        case .model: "This account has no available model for this request. Refresh models or choose a different one."
        }
    }
}

struct PlanRegistration: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let subject: String
    var email: String?
    var tokens: Tokens?
    var selection: String?
    var ordinal: Int?

    struct Tokens: Codable, Equatable, Sendable {
        let access: String
        let refresh: String
        let identity: String?
        let expires: Date
    }
}

struct PlanAuthorization: Sendable {
    static let issuer = "https://auth.openai.com"
    static let resource = "https://api.openai.com/v1"
    static let permission = "chatgpt.tokens.use.direct"
    static let register = "dynamic_agent_client"

    let host: UUID
    let prior: PlanRegistration?
    let redirect: String
    let state: String
    let nonce: String
    private let verifier: String

    init(host: UUID, port: UInt16, prior: PlanRegistration? = nil) throws {
        guard port != 0 else { throw PlanError.callback }
        self.host = host
        self.prior = prior
        redirect = "http://127.0.0.1:\(port)/auth/callback"
        state = try Self.random()
        nonce = try Self.random()
        verifier = try Self.random()
    }

    private static func random() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { throw PlanError.identity }
        return Data(bytes).urlPart
    }

    private static func form(_ fields: [String: String]) throws -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return try fields.keys.sorted().map { key in
            guard let value = fields[key]?.addingPercentEncoding(withAllowedCharacters: safe) else { throw PlanError.callback }
            return key + "=" + value
        }.joined(separator: "&")
    }

    func start() throws -> URL {
        var query = [
            "client_id": prior?.id ?? Self.register, "response_type": "code",
            "ext_agent_host_id": "urn:uuid:" + host.uuidString.lowercased(),
            "redirect_uri": redirect, "resource": Self.resource,
            "scope": "openid profile email offline_access resource.invoke " + Self.permission,
            "state": state, "nonce": nonce, "code_challenge_method": "S256",
            "code_challenge": Data(SHA256.hash(data: Data(verifier.utf8))).urlPart
        ]
        if let prior {
            query["id_token_hint"] = prior.tokens?.identity
            query["login_hint"] = prior.email
        } else { query["agent_name_hint"] = "Formalith" }
        let parameters = try Self.form(query)
        guard let url = URL(string: Self.issuer + "/api/accounts/authorize?" + parameters) else { throw PlanError.callback }
        return url
    }

    struct Grant: Sendable {
        let code: String
        let client: String
    }

    func grant(_ callback: URL) throws -> Grant {
        guard callback.absoluteString.hasPrefix(redirect + "?"),
              let parts = URLComponents(url: callback, resolvingAgainstBaseURL: false),
              parts.fragment == nil, let items = parts.queryItems else { throw PlanError.callback }
        var fields = [String: String]()
        for item in items {
            guard let value = item.value, fields[item.name] == nil else { throw PlanError.callback }
            fields[item.name] = value
        }
        guard fields["state"] == state else { throw PlanError.callback }
        if let reason = fields["error"] {
            throw reason == "access_denied" ? PlanError.declined : PlanError.permission
        }
        guard let code = fields["code"], !code.isEmpty, code.utf8.count <= 4096,
              let issued = fields["client_id"] ?? prior?.id, issued != Self.register,
              issued.wholeMatch(of: #/[A-Za-z0-9_-]{4,256}/#) != nil,
              prior == nil || prior?.id == issued else { throw PlanError.callback }
        return Grant(code: code, client: issued)
    }

    func exchange(_ grant: Grant) throws -> URLRequest {
        try Self.token(["client_id": grant.client, "grant_type": "authorization_code", "code": grant.code,
                        "code_verifier": verifier, "redirect_uri": redirect, "resource": Self.resource])
    }

    static func renew(_ account: PlanRegistration) throws -> URLRequest {
        guard let tokens = account.tokens else { throw PlanError.credentials }
        return try token(["client_id": account.id, "grant_type": "refresh_token", "refresh_token": tokens.refresh,
                          "resource": resource])
    }

    static func revoke(_ account: PlanRegistration) throws -> URLRequest {
        guard let tokens = account.tokens else { throw PlanError.credentials }
        return try token(["client_id": account.id, "token_type_hint": "refresh_token", "token": tokens.refresh],
                         path: "revoke")
    }

    private static func token(_ fields: [String: String], path: String = "token") throws -> URLRequest {
        var request = URLRequest(url: URL(string: issuer + "/api/accounts/oauth/" + path)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = try Data(form(fields).utf8)
        return request
    }
}

struct PlanGrantResponse: Decodable {
    var access_token: String
    var refresh_token: String
    var id_token: String?
    var expires_in: Int
    var token_type: String
    var scope: String?

    func tokens(now: Date, prior: PlanRegistration.Tokens? = nil) throws -> PlanRegistration.Tokens {
        guard token_type.lowercased() == "bearer", !access_token.isEmpty, !refresh_token.isEmpty,
              !access_token.contains(where: { $0.isWhitespace || $0.isNewline }),
              (1...86_400).contains(expires_in) else { throw PlanError.credentials }
        guard scope?.split(separator: " ").contains(Substring(PlanAuthorization.permission)) ?? (prior != nil)
        else { throw PlanError.permission }
        return PlanRegistration.Tokens(access: access_token, refresh: refresh_token,
                                       identity: id_token ?? prior?.identity,
                                       expires: now.addingTimeInterval(TimeInterval(expires_in)))
    }
}

extension Data {
    fileprivate var urlPart: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    init(planPart part: some StringProtocol) throws {
        var encoded = String(part).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        guard let value = Data(base64Encoded: encoded), !value.isEmpty else { throw PlanError.identity }
        self = value
    }
}
