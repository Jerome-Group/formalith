import Foundation
import Security

/// Stores a non-synchronizing credential for the exact API endpoint. Locally signed macOS
/// builds without a Data Protection entitlement use the local macOS Keychain.
public struct ProviderKeychain: Sendable {
    public init() {}

    public func save(_ key: String, for endpoint: OpenAIEndpoint) throws {
        guard !key.isEmpty, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw ProviderError.invalidRequest("Enter a non-empty API key without spaces.")
        }
        let protected = try query(for: endpoint)
        let changes: [String: Any] = [kSecValueData as String: Data(key.utf8),
                                      kSecAttrGeneric as String: Data(UUID().uuidString.utf8)]
        let status = save(changes, query: protected, thisDeviceOnly: true)
        #if os(macOS)
        if status == errSecMissingEntitlement {
            let local = try query(for: endpoint, dataProtection: false)
            try check(save(changes, query: local, thisDeviceOnly: false))
            return
        }
        #endif
        try check(status)
    }

    public func remove(for endpoint: OpenAIEndpoint) throws {
        let status = try SecItemDelete(query(for: endpoint) as CFDictionary)
        #if os(macOS)
        if status == errSecMissingEntitlement || status == errSecItemNotFound || status == errSecSuccess {
            let local = try SecItemDelete(query(for: endpoint, dataProtection: false) as CFDictionary)
            if local != errSecItemNotFound { try check(local) }
            return
        }
        #endif
        if status != errSecItemNotFound { try check(status) }
    }

    public func hasKey(for endpoint: OpenAIEndpoint) throws -> Bool {
        try find(for: endpoint, readData: false) != nil
    }

    func key(for endpoint: OpenAIEndpoint) throws -> String {
        try credential(for: endpoint).key
    }

    func credential(for endpoint: OpenAIEndpoint) throws -> (key: String, label: String?) {
        guard let match = try find(for: endpoint, readData: true),
              let data = match[kSecValueData as String] as? Data,
              let value = String(data: data, encoding: .utf8),
              !value.isEmpty, value.utf8.allSatisfy({ (33...126).contains($0) })
        else { throw ProviderError.missingCredential }
        let label = (match[kSecAttrGeneric as String] as? Data)
            .flatMap { String(data: $0, encoding: .utf8) }.flatMap(UUID.init(uuidString:))
        return (value, label?.uuidString)
    }

    private func find(for endpoint: OpenAIEndpoint, readData: Bool) throws -> [String: Any]? {
        var item: CFTypeRef?
        var query = try self.query(for: endpoint)
        query[kSecReturnAttributes as String] = true
        query[kSecReturnData as String] = readData
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var status = SecItemCopyMatching(query as CFDictionary, &item)
        #if os(macOS)
        if status == errSecMissingEntitlement || status == errSecItemNotFound {
            let local = try self.query(for: endpoint, dataProtection: false)
            query.merge(local) { _, replacement in replacement }
            status = SecItemCopyMatching(query as CFDictionary, &item)
        }
        #endif
        if status == errSecItemNotFound { return nil }
        try check(status)
        return item as? [String: Any]
    }

    private func save(_ changes: [String: Any], query: [String: Any], thisDeviceOnly: Bool) -> OSStatus {
        let update = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
        guard update == errSecItemNotFound else { return update }
        var item = query.merging(changes) { _, new in new }
        if thisDeviceOnly {
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        }
        let added = SecItemAdd(item as CFDictionary, nil)
        if added == errSecDuplicateItem {
            return SecItemUpdate(query as CFDictionary, changes as CFDictionary)
        }
        return added
    }

    private func query(for endpoint: OpenAIEndpoint, dataProtection: Bool = true) throws -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Formalith.OpenAICompatible",
            kSecAttrAccount as String: try endpoint.validatedKey(),
            kSecAttrSynchronizable as String: false
        ]
        #if os(macOS)
        query[kSecUseDataProtectionKeychain as String] = dataProtection
        #endif
        return query
    }

    private func check(_ status: OSStatus) throws {
        if status != errSecSuccess { throw ProviderError.keychainStatus(status) }
    }
}
