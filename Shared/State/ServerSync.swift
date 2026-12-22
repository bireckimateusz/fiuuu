import Foundation

/// Shares the server list between the user's devices through iCloud's key-value store.
/// Passwords and approved fingerprints are not in it; they use iCloud Keychain.
@MainActor
final class ServerSync {
    private let library: ServerLibrary
    private let store = NSUbiquitousKeyValueStore.default
    private let key = "servers"
    /// Set when the user ended sync everywhere, so the other devices stop as well.
    private let endedKey = "syncEnded"
    private var observer: (any NSObjectProtocol)?

    init(library: ServerLibrary) {
        self.library = library
        library.didChange = { [weak self] in self?.upload() }
        observer = NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.receive() }
        }
        receive()
    }

    func receive() {
        guard library.isSynced else { return }
        store.synchronize()
        guard !store.bool(forKey: endedKey) else {
            try? library.setSynced(false)
            return
        }
        if let data = store.data(forKey: key), let remote = try? JSONDecoder().decode(SavedServers.self, from: data) {
            try? library.merge(remote)
            if remote != library.saved { upload() }
        } else {
            upload()
        }
    }

    private func upload() {
        guard library.isSynced, let data = try? JSONEncoder().encode(library.saved) else { return }
        store.set(data, forKey: key)
    }

    func start() throws {
        store.removeObject(forKey: endedKey)
        try library.setSynced(true)
        receive()
    }

    /// Leaves iCloud and the other devices as they are.
    func stopHere() throws {
        try library.setSynced(false)
    }

    /// Takes the list and the secrets out of iCloud. Every device keeps its own copy.
    func stopEverywhere() throws {
        try library.setSynced(false)
        store.set(true, forKey: endedKey)
        store.removeObject(forKey: key)
        store.synchronize()
        try library.removeSecretsFromCloud()
    }
}
