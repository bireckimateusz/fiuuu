import Foundation
import Observation

enum ServerLibraryError: Error {
    case ftpConsentRequired
    case persistenceUnavailable
    case credentialUnavailable
    case profileUnavailable
    case privateKeyRequiresSFTP
}

struct ServerCredentials: Sendable {
    let method: ServerAuthentication
    let secret: String
    let passphrase: String?
}

@MainActor
@Observable
final class ServerLibrary {
    private(set) var profiles: [ServerProfile] = []
    private(set) var loadFailed = false

    private let repository: ProfileRepository
    private let secretStore: KeychainSecretStore

    init(repository: ProfileRepository = ProfileRepository(), secretStore: KeychainSecretStore = KeychainSecretStore()) {
        self.repository = repository
        self.secretStore = secretStore
        do {
            profiles = try repository.load()
        } catch {
            loadFailed = true
        }
    }

    func add(_ profile: ServerProfile, secret: String, passphrase: String? = nil) throws {
        guard !loadFailed else { throw ServerLibraryError.persistenceUnavailable }
        if profile.protocolType == .ftp && !profile.ftpConsentRecorded {
            throw ServerLibraryError.ftpConsentRequired
        }
        guard profile.authenticationMethod != .privateKey || profile.protocolType == .sftp else {
            throw ServerLibraryError.privateKeyRequiresSFTP
        }

        do {
            try store(secret: secret, passphrase: passphrase, method: profile.authenticationMethod, for: profile.id)
        } catch {
            try? secretStore.deleteSecrets(for: profile.id)
            throw error
        }
        let updatedProfiles = profiles + [profile]
        do {
            try repository.save(updatedProfiles)
            profiles = updatedProfiles
        } catch {
            try? secretStore.deleteSecrets(for: profile.id)
            throw error
        }
    }

    func remove(_ profile: ServerProfile) throws {
        guard !loadFailed else { throw ServerLibraryError.persistenceUnavailable }
        guard profiles.contains(where: { $0.id == profile.id }) else {
            throw ServerLibraryError.profileUnavailable
        }
        let updatedProfiles = profiles.filter { $0.id != profile.id }
        let savedCredential: ServerCredentials?
        do {
            savedCredential = try credentials(for: profile)
        } catch ServerLibraryError.credentialUnavailable {
            savedCredential = nil
        }
        do {
            try secretStore.deleteSecrets(for: profile.id)
        } catch {
            if let savedCredential {
                try? store(secret: savedCredential.secret, passphrase: savedCredential.passphrase, method: savedCredential.method, for: profile.id)
            }
            throw error
        }
        do {
            try repository.save(updatedProfiles)
            profiles = updatedProfiles
        } catch {
            if let savedCredential {
                try? store(secret: savedCredential.secret, passphrase: savedCredential.passphrase, method: savedCredential.method, for: profile.id)
            }
            throw error
        }
    }

    func credentials(for profile: ServerProfile) throws -> ServerCredentials {
        let secret: String?
        let passphrase: String?
        switch profile.authenticationMethod {
        case .password:
            secret = try secretStore.password(for: profile.id)
            passphrase = nil
        case .privateKey:
            secret = try secretStore.privateKey(for: profile.id)
            passphrase = try secretStore.privateKeyPassphrase(for: profile.id)
        }
        guard let secret else {
            throw ServerLibraryError.credentialUnavailable
        }
        return ServerCredentials(method: profile.authenticationMethod, secret: secret, passphrase: passphrase)
    }

    private func store(secret: String, passphrase: String?, method: ServerAuthentication, for profileID: UUID) throws {
        switch method {
        case .password:
            try secretStore.setPassword(secret, for: profileID)
        case .privateKey:
            try secretStore.setPrivateKey(secret, for: profileID)
            if let passphrase, !passphrase.isEmpty {
                try secretStore.setPrivateKeyPassphrase(passphrase, for: profileID)
            }
        }
    }

    func pinHostKey(_ fingerprint: String, for profile: ServerProfile) throws {
        guard !loadFailed, let index = profiles.firstIndex(where: { $0.id == profile.id }) else {
            throw ServerLibraryError.profileUnavailable
        }
        var updated = profiles
        updated[index].pinnedHostKeyFingerprint = fingerprint
        try repository.save(updated)
        profiles = updated
    }
}
