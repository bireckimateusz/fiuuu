import Foundation
import Security

enum KeychainSecretError: Error {
    case unexpectedStatus(OSStatus)
    case invalidData
}

enum KeychainSecretPurpose: String, CaseIterable {
    case password
    case privateKey = "private-key"
    case privateKeyPassphrase = "private-key-passphrase"

    func account(for profileID: UUID) -> String {
        switch self {
        case .password: profileID.uuidString
        case .privateKey, .privateKeyPassphrase: "\(profileID.uuidString).\(rawValue)"
        }
    }
}

struct KeychainSecretStore {
    private let service = "com.mateuszbirecki.Fiuuu.server-secret"

    func setPassword(_ password: String, for profileID: UUID) throws {
        try setSecret(password, for: profileID, purpose: .password)
    }

    func password(for profileID: UUID) throws -> String? {
        try secret(for: profileID, purpose: .password)
    }

    func privateKey(for profileID: UUID) throws -> String? {
        try secret(for: profileID, purpose: .privateKey)
    }

    func privateKeyPassphrase(for profileID: UUID) throws -> String? {
        try secret(for: profileID, purpose: .privateKeyPassphrase)
    }

    func setPrivateKey(_ key: String, for profileID: UUID) throws {
        try setSecret(key, for: profileID, purpose: .privateKey)
    }

    func setPrivateKeyPassphrase(_ passphrase: String, for profileID: UUID) throws {
        try setSecret(passphrase, for: profileID, purpose: .privateKeyPassphrase)
    }

    func deleteSecrets(for profileID: UUID) throws {
        for purpose in KeychainSecretPurpose.allCases {
            try deleteSecret(for: profileID, purpose: purpose)
        }
    }

    private func setSecret(_ secret: String, for profileID: UUID, purpose: KeychainSecretPurpose) throws {
        let account = purpose.account(for: profileID)
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let update: [String: Any] = [
            kSecValueData as String: Data(secret.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]

        let status = SecItemUpdate(identity as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = identity
            update.forEach { item[$0.key] = $0.value }
            let addStatus = SecItemAdd(item as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainSecretError.unexpectedStatus(addStatus) }
        } else if status != errSecSuccess {
            throw KeychainSecretError.unexpectedStatus(status)
        }
    }

    private func secret(for profileID: UUID, purpose: KeychainSecretPurpose) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: purpose.account(for: profileID),
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainSecretError.unexpectedStatus(status) }
        guard let data = result as? Data, let secret = String(data: data, encoding: .utf8) else {
            throw KeychainSecretError.invalidData
        }
        return secret
    }

    func deletePassword(for profileID: UUID) throws {
        try deleteSecret(for: profileID, purpose: .password)
    }

    private func deleteSecret(for profileID: UUID, purpose: KeychainSecretPurpose) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: purpose.account(for: profileID)
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainSecretError.unexpectedStatus(status)
        }
    }
}
