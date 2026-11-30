import Foundation
import Security

public protocol SecretStore: Sendable {
    func password(for id: UUID) -> String?
    func setPassword(_ password: String, for id: UUID) throws
    func deletePassword(for id: UUID)
}

public struct KeychainError: Error, CustomStringConvertible {
    public let status: OSStatus
    public var description: String {
        (SecCopyErrorMessageString(status, nil) as String?) ?? "Keychain error \(status)"
    }
}

/// Stores passwords as generic-password items in the login Keychain.
public final class KeychainSecretStore: SecretStore {
    private let service: String

    public init(service: String = AppInfo.bundleID) { self.service = service }

    private func baseQuery(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: id.uuidString]
    }

    public func password(for id: UUID) -> String? {
        var q = baseQuery(id)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func setPassword(_ password: String, for id: UUID) throws {
        let data = Data(password.utf8)
        let update: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(baseQuery(id) as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = baseQuery(id)
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            add[kSecAttrLabel as String] = "IPTV Monitor account"
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public func deletePassword(for id: UUID) {
        SecItemDelete(baseQuery(id) as CFDictionary)
    }
}

/// For tests.
public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private var values: [UUID: String] = [:]
    private let lock = NSLock()

    public init() {}
    public func password(for id: UUID) -> String? { lock.withLock { values[id] } }
    public func setPassword(_ password: String, for id: UUID) throws { lock.withLock { values[id] = password } }
    public func deletePassword(for id: UUID) { lock.withLock { _ = values.removeValue(forKey: id) } }
}

/// Remembers passwords after the first Keychain read, so each one is read at most once per launch.
/// macOS can show an access prompt on a Keychain read; without this, choosing "Allow" (rather than
/// "Always Allow") meant a prompt on every single check.
public final class CachedSecretStore: SecretStore, @unchecked Sendable {
    private let base: SecretStore
    private var cache: [UUID: String] = [:]
    private let lock = NSLock()

    public init(base: SecretStore) { self.base = base }

    public func password(for id: UUID) -> String? {
        if let hit = lock.withLock({ cache[id] }) { return hit }
        guard let value = base.password(for: id) else { return nil }
        lock.withLock { cache[id] = value }
        return value
    }

    public func setPassword(_ password: String, for id: UUID) throws {
        try base.setPassword(password, for: id)
        lock.withLock { cache[id] = password }
    }

    public func deletePassword(for id: UUID) {
        base.deletePassword(for: id)
        lock.withLock { _ = cache.removeValue(forKey: id) }
    }
}
