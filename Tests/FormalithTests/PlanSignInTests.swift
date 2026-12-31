import CryptoKit
import CryptoTokenKit
import Foundation
import Security
import XCTest
@testable import Formalith

private func base64url(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
}

struct TestIssuer {
    private let key: SecKey
    let jwks: Data

    init() throws {
        let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary
        key = try XCTUnwrap(SecKeyCreateRandomKey(attributes, nil))
        let data = try XCTUnwrap(SecKeyCopyExternalRepresentation(XCTUnwrap(SecKeyCopyPublicKey(key)), nil)) as Data
        let root = try XCTUnwrap(TKBERTLVRecord(from: data))
        let fields = try XCTUnwrap(TKBERTLVRecord.sequenceOfRecords(from: root.value))
        let n = base64url(Data(fields[0].value.drop(while: { $0 == 0 })))
        let e = base64url(fields[1].value)
        jwks = try JSONSerialization.data(withJSONObject: ["keys": [["kty": "RSA", "kid": "test-key", "alg": "RS256", "n": n, "e": e]]])
    }

    func token(client: String, nonce: String, user: String = "test-user", date: Date = Date()) throws -> String {
        let header = base64url(Data(#"{"alg":"RS256","kid":"test-key"}"#.utf8))
        let claims: [String: Any] = ["iss": PlanAuthorization.issuer, "aud": client, "nonce": nonce, "sub": user,
                                     "iat": date.timeIntervalSince1970, "exp": date.timeIntervalSince1970 + 3600,
                                     "email": "test@example.org"]
        let payload = try base64url(JSONSerialization.data(withJSONObject: claims))
        let base = header + "." + payload
        let signature = try XCTUnwrap(SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data(base.utf8) as CFData, nil))
        return base + "." + base64url(signature as Data)
    }
}

final class PlanSignInTests: XCTestCase {
    private func fields(_ raw: String) throws -> [String: String] {
        let items = try XCTUnwrap(URLComponents(string: raw)?.queryItems)
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }

    func testRegistrationAndReturningAccountUseExactRedirectAndFreshPKCE() throws {
        let host = UUID()
        let auth = try PlanAuthorization(host: host, port: 55221)
        let fields = try self.fields(auth.start().absoluteString)
        XCTAssertEqual(fields["client_id"], "dynamic_agent_client")
        XCTAssertEqual(fields["ext_agent_host_id"], "urn:uuid:" + host.uuidString.lowercased())
        XCTAssertEqual(fields["agent_name_hint"], "Formalith")
        XCTAssertEqual(fields["redirect_uri"], "http://127.0.0.1:55221/auth/callback")
        XCTAssertEqual(fields["code_challenge_method"], "S256")
        let link = auth.redirect + "?state=" + auth.state + "&code=a%2Bb%3D"
        XCTAssertThrowsError(try auth.grant(XCTUnwrap(URL(string: link))))
        let grant = try auth.grant(XCTUnwrap(URL(string: link + "&client_id=oaiapp_test")))
        let request = try auth.exchange(grant)
        let params = try self.fields("?" + String(decoding: XCTUnwrap(request.httpBody), as: UTF8.self))
        XCTAssertEqual(params["code"], "a+b=")
        XCTAssertEqual(params["client_id"], "oaiapp_test")
        XCTAssertEqual(params["redirect_uri"], fields["redirect_uri"])
        let verifier = try XCTUnwrap(params["code_verifier"])
        XCTAssertEqual(base64url(Data(SHA256.hash(data: Data(verifier.utf8)))), fields["code_challenge"])
        let account = PlanRegistration(id: grant.client, subject: "test-user")
        let second = try PlanAuthorization(host: host, port: 56122, prior: account)
        let next = try self.fields(second.start().absoluteString)
        XCTAssertEqual(next["client_id"], grant.client)
        XCTAssertNil(next["agent_name_hint"])
        XCTAssertNotEqual(next["state"], fields["state"])
        XCTAssertNotEqual(next["nonce"], fields["nonce"])
        XCTAssertNotEqual(next["code_challenge"], fields["code_challenge"])
        let returning = second.redirect + "?state=" + second.state + "&code=next"
        XCTAssertEqual(try second.grant(XCTUnwrap(URL(string: returning))).client, account.id)
        for extra in ["&state=x", "&client_id=other", "&code=again", "&error=access_denied"] {
            XCTAssertThrowsError(try second.grant(XCTUnwrap(URL(string: returning + extra))))
        }
    }

    func testRequiresSignedIdentityMatchingRegistrationAndSeparatePlanGrant() throws {
        let authority = try TestIssuer()
        let keys = try JSONDecoder().decode(PlanIdentity.KeySet.self, from: authority.jwks)
        let now = Date()
        let token = try authority.token(client: "oaiapp_test", nonce: "current", date: now)
        func verify(_ client: String = "oaiapp_test", _ nonce: String = "current",
                    _ subject: String = "test-user", _ date: Date = Date()) throws -> PlanIdentity {
            try PlanIdentity.verify(token, keys: keys, client: client, nonce: nonce, returning: subject, now: date)
        }
        XCTAssertEqual(try verify().subject, "test-user")
        XCTAssertThrowsError(try verify("other"))
        XCTAssertThrowsError(try verify("oaiapp_test", "old"))
        XCTAssertThrowsError(try verify("oaiapp_test", "current", "different"))
        XCTAssertThrowsError(try verify("oaiapp_test", "current", "test-user", now.addingTimeInterval(3601)))
        var grant = PlanGrantResponse(access_token: "test", refresh_token: "renew", id_token: token,
                                      expires_in: 3600, token_type: "Bearer", scope: "openid profile")
        XCTAssertThrowsError(try grant.tokens(now: now)) { XCTAssertEqual($0 as? PlanError, .permission) }
        grant.scope = "resource.invoke chatgpt.tokens.use.direct"
        XCTAssertEqual(try grant.tokens(now: now).expires, now.addingTimeInterval(3600))
    }

    @MainActor func testLoopbackListenerReceivesOneCallbackFromTheBrowser() async throws {
        let callback = PlanCallback()
        let result = try await callback.receive(host: UUID(), prior: nil, timeout: .seconds(6)) { url, cancel in
            let input = try self.fields(url.absoluteString)
            let base = try XCTUnwrap(input["redirect_uri"])
            let state = try XCTUnwrap(input["state"])
            let response = try XCTUnwrap(URL(string: base + "?code=fixture&client_id=oaiapp_test&state=" + state))
            Task {
                do { _ = try await URLSession.shared.data(from: response) }
                catch { cancel() }
            }
        }
        XCTAssertTrue(result.0.redirect.hasPrefix("http://127.0.0.1:"))
        XCTAssertEqual(result.1.client, "oaiapp_test")
    }
}
