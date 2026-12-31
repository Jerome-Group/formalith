import CryptoTokenKit
import Foundation
import Security

struct PlanIdentity: Sendable {
    let subject: String
    let email: String?

    private struct Header: Decodable {
        let alg: String
        let kid: String
        let crit: [String]?
    }

    private struct Claims: Decodable {
        let sub: String
        let iss: String
        let exp: Double
        let iat: Double
        let nbf: Double?
        let nonce: String?
        let azp: String?
        let email: String?
    }

    struct KeySet: Decodable {
        let keys: [Key]
        struct Key: Decodable {
            let kid: String?
            let alg: String?
            let kty: String
            let use: String?
            let n: String?
            let e: String?

            func publicKey() throws -> SecKey {
                guard kty == "RSA", use == nil || use == "sig", alg == nil || alg == "RS256",
                      let n, let e else { throw PlanError.identity }
                let modulus = try Data(planPart: n)
                let exponent = try Data(planPart: e)
                guard (256...1024).contains(modulus.count), exponent.count <= 8 else { throw PlanError.identity }
                func integer(_ value: Data) -> TKBERTLVRecord {
                    let unsigned = (value.first ?? 0) >= 128 ? Data([0]) + value : value
                    return TKBERTLVRecord(tag: 0x02, value: unsigned)
                }
                let pkcs1 = TKBERTLVRecord(tag: 0x30, records: [integer(modulus), integer(exponent)])
                let attrs = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary
                guard let key = SecKeyCreateWithData(pkcs1.data as CFData, attrs, nil),
                      SecKeyGetBlockSize(key) >= 256 else { throw PlanError.identity }
                return key
            }
        }
    }

    static func verify(_ token: String, keys: KeySet, client: String, nonce: String?,
                       returning: String?, now: Date) throws -> Self {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        let decoder = JSONDecoder()
        guard parts.count == 3, token.utf8.count <= 64_000,
              let header = try? decoder.decode(Header.self, from: Data(planPart: parts[0])),
              header.alg == "RS256", !header.kid.isEmpty, header.crit == nil else { throw PlanError.identity }
        let matches = keys.keys.filter { $0.kid == header.kid }
        guard matches.count == 1, let key = try matches.first?.publicKey() else { throw PlanError.identity }
        let message = Data(parts.prefix(2).joined(separator: ".").utf8)
        let signature = try Data(planPart: parts[2])
        guard SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, message as CFData, signature as CFData, nil)
        else { throw PlanError.identity }

        let payload = try Data(planPart: parts[1])
        let timestamp = now.timeIntervalSince1970
        guard let fields = try? decoder.decode(Claims.self, from: payload),
              let json = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              fields.iss == PlanAuthorization.issuer, !fields.sub.isEmpty,
              fields.exp > timestamp, fields.iat <= timestamp + 60, fields.iat < fields.exp,
              (fields.nbf ?? 0) <= timestamp + 60, nonce == nil || fields.nonce == nonce,
              returning == nil || fields.sub == returning, fields.azp == nil || fields.azp == client
        else { throw PlanError.identity }
        let audience = json["aud"] as? [String] ?? (json["aud"] as? String).map { [$0] } ?? []
        guard audience.contains(client), audience.count == 1 || fields.azp == client else { throw PlanError.identity }
        return Self(subject: fields.sub, email: fields.email)
    }
}
