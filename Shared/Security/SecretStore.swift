import Foundation
import Security

enum SecretKind: String, CaseIterable {
    case password, privateKey, passphrase
    /// Fingerprint of the host key or certificate the user approved.
    case identity
}

protocol SecretStore: AnyObject, Sendable {
    func read(_ kind: SecretKind, for server: UUID) throws -> Data?
    func write(_ value: Data?, _ kind: SecretKind, for server: UUID, synced: Bool) throws
}

/// Keeps secrets in the system keychain. Synced ones travel through iCloud Keychain,
/// which is end-to-end encrypted; the others never leave the device.
final class KeychainStore: SecretStore {
    private let service = "com.mateuszbirecki.Fiuuu.server"

    private func query(_ kind: SecretKind, _ server: UUID) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: "\(server.uuidString).\(kind.rawValue)",
            kSecAttrSynchronizable: kSecAttrSynchronizableAny,
            kSecUseDataProtectionKeychain: true,
        ]
    }

    func read(_ kind: SecretKind, for server: UUID) throws -> Data? {
        var query = query(kind, server)
        query[kSecReturnData] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw AppError.keychain(status) }
        return result as? Data
    }

    func write(_ value: Data?, _ kind: SecretKind, for server: UUID, synced: Bool) throws {
        let previous = try read(kind, for: server)
        let status = SecItemDelete(query(kind, server) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw AppError.keychain(status) }
        guard let value else { return }
        do {
            try add(value, kind, server, synced)
        } catch {
            if let previous { try? add(previous, kind, server, synced) }
            throw error
        }
    }

    private func add(_ value: Data, _ kind: SecretKind, _ server: UUID, _ synced: Bool) throws {
        var item = query(kind, server)
        item[kSecValueData] = value
        item[kSecAttrSynchronizable] = synced
        item[kSecAttrAccessible] = synced ? kSecAttrAccessibleWhenUnlocked : kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw AppError.keychain(status) }
    }
}

/// Forgets everything when the app quits. Used by tests, previews and Quick Connect.
final class MemoryStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]

    func read(_ kind: SecretKind, for server: UUID) -> Data? {
        lock.withLock { values["\(server)\(kind)"] }
    }

    func write(_ value: Data?, _ kind: SecretKind, for server: UUID, synced: Bool) {
        lock.withLock { values["\(server)\(kind)"] = value }
    }
}
