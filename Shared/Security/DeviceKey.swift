import CryptoKit
import Foundation
import Security

/// The device's own SSH key. The private half is made inside the Secure Enclave and cannot be
/// exported; what the keychain holds is a wrapped handle that works on this device only.
final class DeviceKey: HardwareSigner {
    private let key: SecureEnclave.P256.Signing.PrivateKey

    private init(_ key: SecureEnclave.P256.Signing.PrivateKey) {
        self.key = key
    }

    static var isSupported: Bool { SecureEnclave.isAvailable }

    private static var query: [CFString: Any] { [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "com.mateuszbirecki.Fiuuu.device-key",
        kSecAttrAccount: "ssh",
        kSecUseDataProtectionKeychain: true,
    ] }

    static func load() throws -> DeviceKey? {
        var query = query
        query[kSecReturnData] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let handle = result as? Data else { throw AppError.keychain(status) }
        return DeviceKey(try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: handle))
    }

    static func loadOrCreate() throws -> DeviceKey {
        if let existing = try load() { return existing }
        var problem: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .privateKeyUsage, &problem) else {
            throw problem?.takeRetainedValue() ?? AppError.keychain(errSecParam)
        }
        let key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: access)
        var item = query
        item[kSecValueData] = key.dataRepresentation
        item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw AppError.keychain(status) }
        return DeviceKey(key)
    }

    var point: Data { key.publicKey.x963Representation }

    func publicKey(comment: String) throws -> PublicKeyInfo {
        try hardwarePublicKey(point: point, comment: comment)
    }

    func sign(message: Data) throws -> Data {
        do {
            return try key.signature(for: message).derRepresentation
        } catch {
            throw FiuuuError.SignerFailed
        }
    }
}
