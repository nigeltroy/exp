import Foundation
import Security
#if DEBUG
import Synchronization
#endif

/// Stores the user's own AI provider keys in the Keychain (this device only, readable after first unlock
/// so a background scan can use them).
nonisolated struct KeychainStore: Sendable {
    static let shared = KeychainStore(service: "com.nigeltroy.exp.apikeys")

    let service: String

    enum KeychainError: Error {
        case unexpectedStatus(OSStatus)
    }

    func key(for provider: AIProvider) -> String? {
        #if DEBUG
        if Self.usesTestKeys { return Self.testKeys.withLock { $0[provider] } }
        #endif
        var query = baseQuery(for: provider)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func hasKey(for provider: AIProvider) -> Bool {
        key(for: provider) != nil
    }

    func setKey(_ value: String, for provider: AIProvider) throws {
        #if DEBUG
        if Self.usesTestKeys { return Self.testKeys.withLock { $0[provider] = value } }
        #endif
        let data = Data(value.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        let query = baseQuery(for: provider)
        let update: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError.unexpectedStatus(status) }
    }

    func removeKey(for provider: AIProvider) throws {
        #if DEBUG
        if Self.usesTestKeys { return Self.testKeys.withLock { $0[provider] = nil } }
        #endif
        let status = SecItemDelete(baseQuery(for: provider) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    #if DEBUG
    /// Unsigned CI builds can't use the Keychain, so UI-test launches (`-uitest.…` arguments) keep keys in memory
    /// for that launch only. Tests only ever seed placeholder keys.
    private static let usesTestKeys = ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("-uitest.") }
    private static let testKeys = Mutex<[AIProvider: String]>([:])
    #endif

    private func baseQuery(for provider: AIProvider) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: provider.rawValue
        ]
    }
}
