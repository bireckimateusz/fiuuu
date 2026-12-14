import Foundation
import Observation

enum ServerLibraryError: Error {
    case ftpConsentRequired
    case persistenceUnavailable
    case credentialUnavailable
    case profileUnavailable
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

    func add(_ profile: ServerProfile, password: String) throws {
        guard !loadFailed else { throw ServerLibraryError.persistenceUnavailable }
        if profile.protocolType == .ftp && !profile.ftpConsentRecorded {
            throw ServerLibraryError.ftpConsentRequired
        }

        try secretStore.setPassword(password, for: profile.id)
        let updatedProfiles = profiles + [profile]
        do {
            try repository.save(updatedProfiles)
            profiles = updatedProfiles
        } catch {
            try? secretStore.deletePassword(for: profile.id)
            throw error
        }
    }

    func remove(_ profile: ServerProfile) throws {
        guard !loadFailed else { throw ServerLibraryError.persistenceUnavailable }
        let updatedProfiles = profiles.filter { $0.id != profile.id }
        let savedPassword = try secretStore.password(for: profile.id)
        try secretStore.deletePassword(for: profile.id)
        do {
            try repository.save(updatedProfiles)
            profiles = updatedProfiles
        } catch {
            if let savedPassword {
                try? secretStore.setPassword(savedPassword, for: profile.id)
            }
            throw error
        }
    }

    func password(for profile: ServerProfile) throws -> String {
        guard let password = try secretStore.password(for: profile.id) else {
            throw ServerLibraryError.credentialUnavailable
        }
        return password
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