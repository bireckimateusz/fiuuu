import Foundation
import Security

enum SecretKind: String, CaseIterable {
    case password, privateKey, passphrase
    /// Fingerprint of the host key or certificate the user approved.
    case identity
}

/// Every secret stays on this device. With sync on there is a second copy in iCloud Keychain,
/// so turning sync off somewhere never takes a password away from another device.
enum SecretPlace { case device, cloud }

protocol SecretStore: AnyObject, Sendable {
    func read(_ kind: SecretKind, for server: UUID, in place: SecretPlace) throws -> Data?
    func write(_ value: Data?, _ kind: SecretKind, for server: UUID, in place: SecretPlace) throws
}

/// iCloud Keychain is end-to-end encrypted. The copies on the device are never backed up elsewhere.
final class KeychainStore: SecretStore {
    func read(_ kind: SecretKind, for server: UUID, in place: SecretPlace) throws -> Data? {
        try Keychain.read("\(server.uuidString).\(kind.rawValue)", in: place)
    }

    func write(_ value: Data?, _ kind: SecretKind, for server: UUID, in place: SecretPlace) throws {
        try Keychain.write(value, "\(server.uuidString).\(kind.rawValue)", in: place)
    }
}

enum Keychain {
    private static func query(_ account: String, _ place: SecretPlace) -> [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "com.mateuszbirecki.Fiuuu.server",
            kSecAttrAccount: account,
            kSecAttrSynchronizable: place == .cloud,
            kSecUseDataProtectionKeychain: true,
        ]
    }

    static func read(_ account: String, in place: SecretPlace) throws -> Data? {
        var query = query(account, place)
        query[kSecReturnData] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw AppError.keychain(status) }
        return result as? Data
    }

    static func write(_ value: Data?, _ account: String, in place: SecretPlace) throws {
        let query = query(account, place)
        var status: OSStatus
        if let value {
            status = SecItemUpdate(query as CFDictionary, [kSecValueData: value] as CFDictionary)
            if status == errSecItemNotFound {
                var item = query
                item[kSecValueData] = value
                item[kSecAttrAccessible] = place == .cloud ? kSecAttrAccessibleWhenUnlocked : kSecAttrAccessibleWhenUnlockedThisDeviceOnly
                status = SecItemAdd(item as CFDictionary, nil)
            }
        } else {
            status = SecItemDelete(query as CFDictionary)
            if status == errSecItemNotFound { return }
        }
        guard status == errSecSuccess else { throw AppError.keychain(status) }
    }
}

/// Forgets everything when the app quits. Used by tests, previews and Quick Connect.
final class MemoryStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]

    func read(_ kind: SecretKind, for server: UUID, in place: SecretPlace) -> Data? {
        lock.withLock { values["\(server)\(kind)\(place)"] }
    }

    func write(_ value: Data?, _ kind: SecretKind, for server: UUID, in place: SecretPlace) {
        lock.withLock { values["\(server)\(kind)\(place)"] = value }
    }
}
