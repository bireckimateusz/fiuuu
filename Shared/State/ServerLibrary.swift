import Foundation
import Observation

/// What the user typed for a server. `nil` fields leave the saved secret alone.
struct NewSecrets {
    var password: String?
    var privateKey: String?
    var passphrase: String?
}

/// A secret with the place it was entered for, so a changed address cannot redirect it.
private struct BoundSecret: Codable {
    var value: String
    var endpoint: String
}

struct SavedServers: Codable, Equatable {
    var profiles: [ServerProfile] = []
    /// Deletions are remembered so another device does not bring a server back.
    var deleted: [UUID: Date] = [:]

    /// Keeps the newer version of every server. The order of the arguments does not matter.
    func merged(with other: SavedServers) -> SavedServers {
        let deleted = deleted.merging(other.deleted) { max($0, $1) }
        var newest: [UUID: ServerProfile] = [:]
        for profile in profiles + other.profiles {
            if let known = newest[profile.id], known.updatedAt >= profile.updatedAt { continue }
            newest[profile.id] = profile
        }
        let kept = newest.values.filter { profile in deleted[profile.id].map { $0 < profile.updatedAt } ?? true }
        return SavedServers(profiles: kept.sorted { $0.id.uuidString < $1.id.uuidString }, deleted: deleted)
    }
}

@MainActor
@Observable
final class ServerLibrary {
    private(set) var saved = SavedServers()
    private(set) var loadError: AppError?

    @ObservationIgnored private let file: URL?
    @ObservationIgnored private let keychain: SecretStore
    /// Quick Connect servers live only until the app quits.
    private var temporary: [ServerProfile] = []
    @ObservationIgnored private let memory = MemoryStore()
    /// Called after every local change.
    @ObservationIgnored var didChange: (() -> Void)?

    static let syncSettingKey = "syncServers"
    var isSynced: Bool { AppFolders.defaults.bool(forKey: Self.syncSettingKey) }

    var profiles: [ServerProfile] {
        saved.profiles.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    init(file: URL? = AppFolders.servers, secrets: SecretStore = KeychainStore()) {
        self.file = file
        keychain = secrets
        reload()
    }

    /// Reads the list again. The share extension and the app use the same file.
    func reload() {
        guard let file, FileManager.default.fileExists(atPath: file.path) else { return }
        do {
            saved = try JSONDecoder().decode(SavedServers.self, from: Data(contentsOf: file))
            loadError = nil
        } catch {
            loadError = .storageUnreadable
        }
    }

    func profile(_ id: UUID?) -> ServerProfile? {
        saved.profiles.first { $0.id == id } ?? temporary.first { $0.id == id }
    }

    func isTemporary(_ profile: ServerProfile) -> Bool {
        temporary.contains { $0.id == profile.id }
    }

    /// Remembers a server until the app quits, without writing anything down.
    func addTemporary(_ profile: ServerProfile, password: String) throws {
        temporary.append(profile)
        try write(password, .password, for: profile)
    }

    private func store(for id: UUID) -> SecretStore {
        temporary.contains { $0.id == id } ? memory : keychain
    }

    func save(_ profile: ServerProfile, secrets new: NewSecrets = NewSecrets()) throws {
        var profile = profile
        profile.host = profile.host.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        profile.updatedAt = .now
        let kinds: [(SecretKind, String?)] = [(.password, new.password), (.privateKey, new.privateKey), (.passphrase, new.passphrase)]
        for case let (kind, value?) in kinds {
            try write(value.isEmpty ? nil : value, kind, for: profile)
        }
        var next = saved
        next.profiles.removeAll { $0.id == profile.id }
        next.profiles.append(profile)
        next.deleted[profile.id] = nil
        try store(next)
        didChange?()
    }

    func remove(_ profile: ServerProfile) throws {
        var next = saved
        next.profiles.removeAll { $0.id == profile.id }
        next.deleted[profile.id] = .now
        try store(next)
        for kind in SecretKind.allCases {
            try store(nil, kind, for: profile.id)
        }
        didChange?()
    }

    func merge(_ other: SavedServers) throws {
        let next = saved.merged(with: other)
        guard next != saved else { return }
        let removed = saved.profiles.filter { profile in !next.profiles.contains { $0.id == profile.id } }
        try store(next)
        for profile in removed {
            for kind in SecretKind.allCases {
                try store(nil, kind, for: profile.id)
            }
        }
        copySecretsFromCloud()
    }

    private func store(_ next: SavedServers) throws {
        guard loadError == nil else { throw AppError.storageUnreadable }
        if let file {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(next).write(to: file, options: [.atomic, .completeFileProtection])
        }
        saved = next
    }

    // MARK: Secrets

    private func place(of kind: SecretKind, _ profile: ServerProfile) -> String {
        kind == .identity ? profile.endpoint : profile.account
    }

    private func write(_ value: String?, _ kind: SecretKind, for profile: ServerProfile) throws {
        try store(value.map { try JSONEncoder().encode(BoundSecret(value: $0, endpoint: place(of: kind, profile))) }, kind, for: profile.id)
    }

    private func store(_ data: Data?, _ kind: SecretKind, for id: UUID) throws {
        let store = store(for: id)
        try store.write(data, kind, for: id, in: .device)
        if isSynced, store === keychain { try store.write(data, kind, for: id, in: .cloud) }
    }

    private func read(_ kind: SecretKind, for profile: ServerProfile) throws -> String? {
        let store = store(for: profile.id)
        var data = try store.read(kind, for: profile.id, in: .device)
        if isSynced, store === keychain, let shared = try store.read(kind, for: profile.id, in: .cloud), shared != data {
            // Changed on another device.
            try store.write(shared, kind, for: profile.id, in: .device)
            data = shared
        }
        guard let data else { return nil }
        let bound = try JSONDecoder().decode(BoundSecret.self, from: data)
        guard bound.endpoint == place(of: kind, profile) else { throw AppError.addressChanged }
        return bound.value
    }

    /// Keeps this device independent of what happens in iCloud later.
    func copySecretsFromCloud() {
        for profile in saved.profiles {
            for kind in SecretKind.allCases { _ = try? read(kind, for: profile) }
        }
    }

    func hasSecret(_ kind: SecretKind, for profile: ServerProfile) -> Bool {
        (try? read(kind, for: profile)) != nil
    }

    /// True when a secret is saved, but for another protocol, address or user than `profile` has now.
    func hasSecretForAnotherPlace(_ kind: SecretKind, for profile: ServerProfile) -> Bool {
        do {
            _ = try read(kind, for: profile)
            return false
        } catch {
            return error as? AppError == .addressChanged
        }
    }

    func trustedFingerprint(for profile: ServerProfile) throws -> String? {
        do {
            return try read(.identity, for: profile)
        } catch AppError.addressChanged {
            return nil
        }
    }

    func trust(_ identity: ServerIdentity, for profile: ServerProfile) throws {
        try write(identity.fingerprint, .identity, for: profile)
    }

    func credential(for profile: ServerProfile) throws -> Credential {
        switch profile.signInMethod {
        case .password:
            guard let password = try read(.password, for: profile) else { throw AppError.credentialMissing }
            return .password(password: password)
        case .privateKey:
            guard let key = try read(.privateKey, for: profile) else { throw AppError.credentialMissing }
            return .privateKey(text: key, passphrase: try read(.passphrase, for: profile))
        case .deviceKey:
            guard let key = try DeviceKey.load() else { throw AppError.deviceKeyMissing }
            return .hardwareKey(point: key.point, signer: key)
        }
    }

    func setSynced(_ synced: Bool) throws {
        if synced {
            try eachSecret { id, kind in
                // Another device may already have shared a newer one.
                if try keychain.read(kind, for: id, in: .cloud) == nil {
                    try keychain.write(keychain.read(kind, for: id, in: .device), kind, for: id, in: .cloud)
                }
            }
        } else {
            copySecretsFromCloud()
        }
        AppFolders.defaults.set(synced, forKey: Self.syncSettingKey)
        didChange?()
    }

    func removeSecretsFromCloud() throws {
        try eachSecret { try keychain.write(nil, $1, for: $0, in: .cloud) }
    }

    private func eachSecret(_ work: (UUID, SecretKind) throws -> Void) throws {
        for profile in saved.profiles {
            for kind in SecretKind.allCases { try work(profile.id, kind) }
        }
    }
}
