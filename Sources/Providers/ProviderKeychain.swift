import Foundation
import Security

public struct ProviderKeychain: Sendable {
    public init() {}

    public func save(_ key: String, for endpoint: OpenAIEndpoint) throws {
        guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw ProviderError.invalidRequest("Enter a non-empty API key without spaces.")
        }
        let query = try query(for: endpoint)
        let changes: [String: Any] = [kSecValueData as String: Data(key.utf8)]
        let update = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
        if update == errSecItemNotFound {
            var item = query.merging(changes) { _, new in new }
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let status = SecItemAdd(item as CFDictionary, nil)
            if status == errSecDuplicateItem {
                try check(SecItemUpdate(query as CFDictionary, changes as CFDictionary))
            } else {
                try check(status)
            }
        } else {
            try check(update)
        }
    }

    public func remove(for endpoint: OpenAIEndpoint) throws {
        let status = try SecItemDelete(query(for: endpoint) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    public func hasKey(for endpoint: OpenAIEndpoint) throws -> Bool {
        let status = try SecItemCopyMatching(query(for: endpoint) as CFDictionary, nil)
        if status == errSecItemNotFound { return false }
        try check(status)
        return true
    }

    func key(for endpoint: OpenAIEndpoint) throws -> String {
        var query = try query(for: endpoint)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { throw ProviderError.missingCredential }
        try check(status)
        guard let data = result as? Data, let value = String(data: data, encoding: .utf8),
              !value.isEmpty, value.utf8.allSatisfy({ (33...126).contains($0) })
        else { throw ProviderError.missingCredential }
        return value
    }

    private func query(for endpoint: OpenAIEndpoint) throws -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Formalith.OpenAICompatible",
            kSecAttrAccount as String: try endpoint.validatedKey(),
            kSecAttrSynchronizable as String: false
        ]
        #if os(macOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }

    private func check(_ status: OSStatus) throws {
        if status != errSecSuccess { throw ProviderError.keychainStatus(status) }
    }
}
