import Foundation
import Security

/// What the app keeps between launches. Stored as one Keychain item (the session cookie is a credential).
struct StoredSession: Codable, Sendable {
    var server: String
    var username: String
    var cookie: SessionCookie?
}

enum Keychain {
    private static let service = (Bundle.main.bundleIdentifier ?? "agenthub") + ".session"
    private static let account = "default"

    private static func baseQuery() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func load() -> StoredSession? {
        var q = baseQuery()
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(StoredSession.self, from: data)
    }

    @discardableResult
    static func save(_ s: StoredSession) -> Bool {
        guard let data = try? JSONEncoder().encode(s) else { return false }
        let attrs: [String: Any] = [kSecValueData as String: data,
                                    kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let status = SecItemUpdate(baseQuery() as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var add = baseQuery()
            add.merge(attrs) { _, new in new }
            return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    static func clearCookie() {
        guard var s = load() else { return }
        s.cookie = nil
        save(s)
    }
}
