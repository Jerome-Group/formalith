import Foundation
import Security

/// Device grants stay outside workspace folders, backups and cloud keychains.
@MainActor
final class DeviceStore {
    private let key: String?
    private var transient: Data?

    private var beforeSave: (() throws -> Void)?

    static func memory(beforeSave: (() throws -> Void)? = nil) -> DeviceStore {
        let store = DeviceStore(key: nil)
        store.beforeSave = beforeSave
        return store
    }

    private init(key: String?) { self.key = key }

    init(_ role: String, defaults: UserDefaults) {
        let name = "device.installation"
        let installation = defaults.string(forKey: name) ?? UUID().uuidString
        defaults.set(installation, forKey: name)
        key = role + "." + installation
    }

    enum Failure: LocalizedError {
        case unavailable
        var errorDescription: String? { "Unlock this device and allow Formalith to use its Keychain, then try again." }
    }

    func read<T: Decodable>(_ type: T.Type) throws -> T? {
        if key == nil { return try transient.map { try JSONDecoder().decode(type, from: $0) } }
        var result: CFTypeRef?
        let status = query { attributes in
            var search = attributes
            search[kSecReturnData as String] = true
            search[kSecMatchLimit as String] = kSecMatchLimitOne
            return SecItemCopyMatching(search as CFDictionary, &result)
        }
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = result as? Data else { throw Failure.unavailable }
        return try JSONDecoder().decode(type, from: bytes)
    }

    func save(_ item: some Encodable) throws {
        let bytes = try JSONEncoder().encode(item)
        guard key != nil else { try beforeSave?(); transient = bytes; return }
        let status = query { attributes in
            let change = [kSecValueData as String: bytes]
            let update = SecItemUpdate(attributes as CFDictionary, change as CFDictionary)
            guard update == errSecItemNotFound else { return update }
            var insert = attributes.merging(change) { _, new in new }
            if attributes[kSecUseDataProtectionKeychain as String] as? Bool == true {
                insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            }
            return SecItemAdd(insert as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure.unavailable }
    }

    func remove() throws {
        guard key != nil else { transient = nil; return }
        let status = query(deleting: true) { SecItemDelete($0 as CFDictionary) }
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure.unavailable }
    }

    private func query(deleting: Bool = false, _ body: ([String: Any]) -> OSStatus) -> OSStatus {
        guard let key else { return errSecParam }
        var attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Formalith.Device",
            kSecAttrAccount as String: key,
            kSecAttrSynchronizable as String: false,
            kSecUseDataProtectionKeychain as String: true
        ]
        let status = body(attributes)
        #if os(macOS)
        if status == errSecMissingEntitlement || status == errSecItemNotFound || (deleting && status == errSecSuccess) {
            attributes[kSecUseDataProtectionKeychain as String] = false
            let local = body(attributes)
            return local == errSecItemNotFound && status == errSecSuccess ? status : local
        }
        #endif
        return status
    }
}
