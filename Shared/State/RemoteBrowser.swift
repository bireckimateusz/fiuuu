import Foundation
import Observation

/// Browsing and changing one server.
@MainActor
@Observable
final class RemoteBrowser: Identifiable {
    enum Phase: Equatable {
        case idle, connecting, ready
        /// The user ended the session, so nothing connects again by itself.
        case disconnected
        case failed(String)
    }

    private(set) var profile: ServerProfile
    private(set) var phase = Phase.idle
    private(set) var home = "/"
    private(set) var listings: [String: [RemoteEntry]] = [:]
    private(set) var loading: Set<String> = []
    private(set) var folderProblems: [String: String] = [:]
    /// The folders opened from the starting folder on iPhone and iPad.
    var path: [String] = []
    /// Set while the user has to decide whether to trust the server.
    var question: IdentityQuestion?
    /// A failed change, shown once.
    var problem: Problem?

    nonisolated let id = UUID()
    @ObservationIgnored private let library: ServerLibrary
    @ObservationIgnored private let log: ActivityLog
    @ObservationIgnored private var connection: Connection?
    @ObservationIgnored private var opening: Task<Connection, Error>?
    @ObservationIgnored private var lastUse = Date.distantPast

    init(profile: ServerProfile, library: ServerLibrary, log: ActivityLog) {
        self.profile = profile
        self.library = library
        self.log = log
    }

    var isConnected: Bool { phase == .ready }

    func connect() async {
        guard phase != .connecting, connection == nil else { return }
        _ = try? await openConnection()
    }

    func disconnect() {
        opening?.cancel()
        opening = nil
        connection?.close()
        connection = nil
        if phase != .idle, phase != .disconnected { log.add(.status, profile.displayName, tr("Rozłączono.", "Disconnected.")) }
        phase = .disconnected
        path = []
        listings = [:]
        loading = []
        folderProblems = [:]
    }

    func trust(_ question: IdentityQuestion) async {
        do {
            try library.trust(question.identity, for: profile)
            log.add(.status, profile.displayName, tr("Tożsamość serwera potwierdzona.", "Server identity approved."))
            self.question = nil
            phase = .idle
            await connect()
        } catch {
            phase = .failed(explain(error))
        }
    }

    func refuse() {
        question = nil
        phase = .failed(tr("Nie połączono, bo tożsamość serwera nie została potwierdzona.", "Not connected, because the server identity was not approved."))
    }

    private func openConnection() async throws -> Connection {
        if let connection { return connection }
        if let opening { return try await opening.value }
        profile = library.profile(profile.id) ?? profile
        phase = .connecting
        log.add(.status, profile.displayName, tr("Łączenie z \(profile.host):\(profile.port) (\(profile.protocolType.title))…", "Connecting to \(profile.host):\(profile.port) (\(profile.protocolType.title))…"))
        let task = Task { [library, profile] in try await library.connect(to: profile) }
        opening = task
        do {
            let opened = try await task.value
            guard !task.isCancelled else {
                opened.close()
                throw FiuuuError.Cancelled
            }
            opening = nil
            connection = opened
            home = opened.home
            phase = .ready
            lastUse = .now
            log.add(.response, profile.displayName, tr("Zalogowano.", "Logged in.") + (profile.protocolType.isEncrypted ? "" : " " + tr("Połączenie NIE jest szyfrowane.", "The connection is NOT encrypted.")))
            return opened
        } catch {
            if !task.isCancelled {
                opening = nil
                question = error.identityQuestion
                phase = .failed(explain(error))
                // Meeting a server for the first time is not a failure.
                log.add(question?.isChange == false ? .status : .error, profile.displayName, explain(error))
            }
            throw error
        }
    }

    /// Runs `work`. A request that changes nothing is repeated once over a new connection.
    @discardableResult
    func perform<Value: Sendable>(
        _ what: String, repeatable: Bool = false, _ work: @escaping @Sendable (RemoteSession) throws -> Value
    ) async throws -> Value {
        let current = try await openConnection()
        log.add(.command, profile.displayName, what)
        do {
            let value = try await current.run(work)
            lastUse = .now
            return value
        } catch {
            guard error.isTemporary else {
                log.add(.error, profile.displayName, explain(error))
                throw error
            }
            current.close()
            if connection === current { connection = nil }
            if repeatable {
                let value = try await openConnection().run(work)
                lastUse = .now
                return value
            }
            log.add(.error, profile.displayName, explain(error))
            throw error
        }
    }

    // MARK: Listings

    var startFolder: String {
        let folder = profile.startFolder.trimmingCharacters(in: .whitespaces)
        if folder.isEmpty { return home }
        return folder.hasPrefix("/") ? folder : (home == "/" ? "/\(folder)" : "\(home)/\(folder)")
    }

    func load(_ folder: String, refresh: Bool = false) async {
        guard !loading.contains(folder), refresh || listings[folder] == nil else { return }
        loading.insert(folder)
        defer { loading.remove(folder) }
        do {
            let entries = try await perform(tr("Odczyt folderu \(folder)", "Reading folder \(folder)"), repeatable: true) { try $0.list(folder: folder) }
            listings[folder] = entries
            folderProblems[folder] = nil
            log.add(.response, profile.displayName, itemCount(entries.count))
        } catch {
            guard (error as? FiuuuError) != .Cancelled else { return }
            folderProblems[folder] = explain(error)
        }
    }

    /// Reads the folder again when the app comes back after a break, when the old connection is likely dead.
    func refreshAfterBreak(_ folder: String) async {
        if isConnected, Date.now.timeIntervalSince(lastUse) > 30 { await load(folder, refresh: true) }
    }

    // MARK: Changes

    private func change(_ folder: String, _ what: String, failure: String, _ work: @escaping @Sendable (RemoteSession) throws -> Void) async {
        do {
            try await perform(what, work)
        } catch {
            problem = Problem(failure, error)
        }
        await load(folder, refresh: true)
    }

    func createFolder(_ name: String, in folder: String) async {
        await change(folder, tr("Nowy folder \(name)", "New folder \(name)"), failure: tr("Nie utworzono folderu", "The folder was not created")) {
            try $0.createFolder(path: joinRemotePath(folder: folder, name: name))
        }
    }

    func rename(_ entry: RemoteEntry, to name: String) async {
        let folder = remoteParent(path: entry.path)
        guard name != entry.name else { return }
        await change(folder, tr("Zmiana nazwy \(entry.name) na \(name)", "Renaming \(entry.name) to \(name)"), failure: tr("Nie zmieniono nazwy", "Not renamed")) {
            try $0.rename(from: entry.path, to: joinRemotePath(folder: folder, name: name))
        }
    }

    func delete(_ entries: [RemoteEntry]) async {
        guard let first = entries.first else { return }
        await change(remoteParent(path: first.path), tr("Usuwanie: \(itemCount(entries.count))", "Deleting \(itemCount(entries.count))"), failure: tr("Nie usunięto wszystkiego", "Not everything was deleted")) { session in
            for entry in entries { try session.delete(entry: entry) }
        }
        for entry in entries { listings[entry.path] = nil }
    }

    func setPermissions(_ mode: UInt32, for entry: RemoteEntry) async {
        await change(remoteParent(path: entry.path), "chmod \(String(mode, radix: 8)) \(entry.name)", failure: tr("Nie zmieniono uprawnień", "The permissions were not changed")) {
            try $0.setPermissions(path: entry.path, mode: mode)
        }
    }
}

extension RemoteEntry: Identifiable {
    public var id: String { path }

    var modified: Date? { modifiedAt.map { Date(timeIntervalSince1970: TimeInterval($0)) } }

    /// `rwxr-xr-x`
    var permissionText: String {
        guard let permissions else { return "" }
        return String((0..<9).map { bit in
            permissions & (0o400 >> UInt32(bit)) == 0 ? "-" : Array("rwx")[bit % 3]
        })
    }
}
