import Foundation
import Observation

/// Sends and receives files, two at a time per server, and keeps unfinished work between launches.
@MainActor
@Observable
final class TransferQueue {
    private(set) var transfers: [Transfer] = []
    private(set) var speeds: [UUID: Double] = [:]
    /// Seconds until the next attempt, for transfers that lost their connection.
    private(set) var retries: [UUID: Int] = [:]
    /// Bumped when an upload finishes, so open folders can refresh.
    private(set) var changedFolders: [String: Int] = [:]

    /// An upload found its name taken when its turn came, and the user has not been asked yet.
    var asksToReplace = false

    @ObservationIgnored private let library: ServerLibrary
    @ObservationIgnored private let log: ActivityLog
    @ObservationIgnored private let file: URL?
    @ObservationIgnored private var tasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var active: [UUID: Connection] = [:]
    @ObservationIgnored private var spare: [UUID: [Connection]] = [:]
    @ObservationIgnored private var samples: [UUID: (time: Date, bytes: UInt64)] = [:]
    @ObservationIgnored private(set) var isSuspended = false

    private let perServer = 2
    private let retryDelays: [Double] = [2, 5, 15, 30, 60]

    init(library: ServerLibrary, log: ActivityLog, file: URL? = AppFolders.queue) {
        self.library = library
        self.log = log
        self.file = file
        guard let file else { return }
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([Transfer].self, from: data) {
            transfers = saved.map { transfer in
                var transfer = transfer
                // Work never starts by itself after a launch.
                if transfer.isActive { transfer.state = .paused }
                return transfer
            }
        }
        deleteForgottenCopies()
    }

    var activeCount: Int { transfers.lazy.filter(\.isActive).count }
    var pausedCount: Int { transfers.lazy.filter { $0.state == .paused }.count }
    var unfinishedCount: Int { transfers.lazy.filter { $0.state != .done }.count }
    var failedCount: Int { transfers.lazy.filter (\.isFailed).count }

    /// Uploads that wait for the user to say whether they may replace a file.
    var blocked: [Transfer] { transfers.filter { $0.isFailed && $0.isNameTaken == true } }

    /// The transfer shown under the file list.
    var current: Transfer? {
        transfers.first { $0.state == .running } ?? transfers.first { $0.state == .waiting }
    }

    /// Progress of everything that still runs, by size.
    var overall: (done: UInt64, total: UInt64) {
        transfers.lazy.filter(\.isActive).reduce(into: (0, 0)) { sum, transfer in
            sum.done = [sum.done, transfer.transferred].total
            sum.total = [sum.total, transfer.total ?? transfer.transferred].total
        }
    }

    func add(_ new: [Transfer]) {
        transfers.append(contentsOf: new)
        save()
        pump()
    }

    // MARK: Controls

    func pause(_ id: UUID) {
        guard update(id, { if $0.isActive { $0.state = .paused } }) else { return }
        stop(id)
        save()
        pump()
    }

    func resume(_ id: UUID) {
        guard update(id, { if !$0.isActive, $0.state != .done { $0.state = .waiting } }) else { return }
        save()
        pump()
    }

    /// Sends the blocked uploads again, this time over the files on the server.
    func replaceExisting() {
        for id in blocked.map(\.id) {
            update(id) {
                $0.replacesExisting = true
                $0.isNameTaken = nil
                $0.state = .waiting
            }
        }
        save()
        pump()
    }

    func skipExisting() {
        for id in blocked.map(\.id) { remove(id) }
    }

    func pauseAll() {
        let active = transfers.filter(\.isActive).map(\.id)
        for id in active { update(id) { $0.state = .paused } }
        for id in active { stop(id) }
        save()
    }

    /// Continues what was paused and, unless told otherwise, tries again what failed.
    func resumeAll(includingFailed: Bool = true) {
        for index in transfers.indices where transfers[index].state == .paused || includingFailed && transfers[index].isFailed {
            transfers[index].state = .waiting
        }
        save()
        pump()
    }

    /// Takes a transfer off the list and cleans up what it left behind.
    func remove(_ id: UUID) {
        guard let transfer = transfers.first(where: { $0.id == id }) else { return }
        stop(id)
        transfers.removeAll { $0.id == id }
        speeds[id] = nil
        save()
        if transfer.state != .done { discardRemains(of: transfer) }
        deleteOutgoingCopy(of: transfer)
        pump()
    }

    func clearFinished() {
        for transfer in transfers where transfer.isFinished { remove(transfer.id) }
    }

    func clearFailed() {
        for transfer in transfers where transfer.isFailed { remove(transfer.id) }
    }

    private func stop(_ id: UUID) {
        tasks[id]?.cancel()
        active[id]?.close()
    }

    // MARK: Background

    /// The system is about to freeze the app. Everything keeps its place.
    func suspend() {
        isSuspended = true
        for (id, connection) in active {
            tasks[id]?.cancel()
            connection.close()
        }
        closeSpare()
        save()
    }

    func wake() {
        guard isSuspended else { return }
        isSuspended = false
        pump()
    }

    // MARK: Work

    private func pump() {
        guard !isSuspended else { return }
        for transfer in transfers where transfer.state == .waiting && tasks[transfer.id] == nil {
            let busy = transfers.lazy.filter { $0.serverID == transfer.serverID && self.tasks[$0.id] != nil }.count
            guard busy < perServer else { continue }
            // Two uploads of one file at once would both find its name free.
            guard !transfers.contains(where: { $0.hasSameTarget(as: transfer) && tasks[$0.id] != nil }) else { continue }
            tasks[transfer.id] = Task { await run(transfer.id) }
        }
        if tasks.isEmpty { closeSpare() }
    }

    private func run(_ id: UUID) async {
        defer {
            tasks[id] = nil
            active[id] = nil
            samples[id] = nil
            speeds[id] = nil
            retries[id] = nil
            save()
            pump()
        }
        update(id) { $0.state = .running }
        var attempt = 0
        while let transfer = transfers.first(where: { $0.id == id }), transfer.state == .running {
            do {
                try await attemptTransfer(transfer)
                finish(id)
                return
            } catch {
                if let connection = active.removeValue(forKey: id) { connection.close() }
                guard let now = transfers.first(where: { $0.id == id }), now.state == .running else { return }
                if isSuspended || error is CancellationError || (error as? FiuuuError) == .Cancelled {
                    update(id) { $0.state = .waiting }
                    return
                }
                // Progress since the last break earns a fresh set of attempts.
                if now.transferred > transfer.transferred { attempt = 0 }
                guard error.isTemporary, attempt < retryDelays.count else {
                    let isNameTaken = transfer.direction == .upload && (error as? FiuuuError) == .AlreadyExists
                    update(id) {
                        $0.state = .failed(explain(error))
                        $0.isNameTaken = isNameTaken
                    }
                    if isNameTaken { asksToReplace = true }
                    log.add(.error, transfer.serverName, "\(transfer.name): \(explain(error))")
                    return
                }
                log.add(.status, transfer.serverName, tr("\(transfer.name): ponowna próba za \(Int(retryDelays[attempt])) s", "\(transfer.name): trying again in \(Int(retryDelays[attempt])) s"))
                samples[id] = nil
                speeds[id] = nil
                retries[id] = Int(retryDelays[attempt])
                try? await Task.sleep(for: .seconds(retryDelays[attempt]))
                retries[id] = nil
                attempt += 1
                if isSuspended {
                    update(id) { if $0.state == .running { $0.state = .waiting } }
                    return
                }
            }
        }
    }

    private func attemptTransfer(_ transfer: Transfer) async throws {
        guard let profile = library.profile(transfer.serverID) else { throw AppError.credentialMissing }
        let connection: Connection
        if let ready = spare[profile.id]?.popLast() {
            connection = ready
        } else {
            connection = try await library.connect(to: profile)
        }
        try Task.checkCancellation()
        active[transfer.id] = connection
        log.add(.command, transfer.serverName, transfer.direction == .upload ? tr("Wysyłanie \(transfer.remotePath)", "Uploading \(transfer.remotePath)") : tr("Pobieranie \(transfer.remotePath)", "Downloading \(transfer.remotePath)"))

        let reporter = Reporter { [weak self] done, total in
            Task { @MainActor in self?.report(transfer.id, done, total) }
        }
        switch transfer.direction {
        case .upload: try await upload(transfer, profile, connection, reporter)
        case .download: try await download(transfer, connection, reporter)
        }
        active[transfer.id] = nil
        spare[profile.id, default: []].append(connection)
    }

    private func upload(_ transfer: Transfer, _ profile: ServerProfile, _ connection: Connection, _ reporter: Reporter) async throws {
        var transfer = transfer
        let source = transfer.local.url
        let facts = try FileFacts(source)
        if transfer.transferred > 0, facts.size != transfer.total || facts.modifiedAt != transfer.modifiedAt {
            transfer.partialID = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        }
        transfer.total = facts.size
        transfer.modifiedAt = facts.modifiedAt
        update(transfer.id) {
            $0.partialID = transfer.partialID
            $0.total = transfer.total
            $0.modifiedAt = transfer.modifiedAt
        }
        let options = UploadOptions(
            transferId: transfer.partialID,
            replaceExisting: transfer.replacesExisting,
            writeDirectly: profile.writesDirectly,
            modifiedAt: transfer.modifiedAt
        )
        let target = transfer.remotePath
        _ = try await connection.run {
            try $0.upload(localPath: source.path, remotePath: target, options: options, observer: reporter)
        }
    }

    private func download(_ transfer: Transfer, _ connection: Connection, _ reporter: Reporter) async throws {
        let target = transfer.local.url
        let partial = Self.partialFile(for: transfer)
        let known = (size: transfer.total, modifiedAt: transfer.modifiedAt)
        let source = transfer.remotePath
        let current = try await connection.run { session in
            let entry = try session.stat(path: source)
            // Bytes from an older version of the file must not be continued.
            let isSame = entry.size == known.size && entry.modifiedAt == known.modifiedAt
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            _ = try session.download(remotePath: source, localPath: partial.path, resume: isSame, observer: reporter)
            return entry
        }
        if let time = current.modified {
            try? FileManager.default.setAttributes([.modificationDate: time], ofItemAtPath: partial.path)
        }
        if transfer.replacesExisting, FileManager.default.fileExists(atPath: target.path) {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: partial)
        } else {
            let folder = target.deletingLastPathComponent()
            let name = AppFolders.freeName(target.lastPathComponent) { FileManager.default.fileExists(atPath: folder.appending(path: $0).path) }
            try FileManager.default.moveItem(at: partial, to: folder.appending(path: name))
        }
    }

    static func partialFile(for transfer: Transfer) -> URL {
        transfer.local.url.deletingLastPathComponent().appending(path: ".fiuuu-\(transfer.partialID).part")
    }

    private func finish(_ id: UUID) {
        update(id) {
            $0.state = .done
            $0.transferred = $0.total ?? $0.transferred
        }
        guard let transfer = transfers.first(where: { $0.id == id }) else { return }
        log.add(.response, transfer.serverName, tr("Gotowe: \(transfer.name)", "Done: \(transfer.name)"))
        deleteOutgoingCopy(of: transfer)
        if transfer.direction == .upload { changedFolders["\(transfer.serverID)\(transfer.folder)", default: 0] += 1 }
        // A long session must not grow the list without end.
        let done = transfers.filter { $0.state == .done }
        if done.count > 500, let oldest = done.first { transfers.removeAll { $0.id == oldest.id } }
    }

    func changes(in folder: String, on server: UUID) -> Int {
        changedFolders["\(server)\(folder)", default: 0]
    }

    private func report(_ id: UUID, _ done: UInt64, _ total: UInt64?) {
        guard update(id, {
            $0.transferred = done
            if let total { $0.total = total }
        }) else { return }
        guard let last = samples[id] else {
            samples[id] = (.now, done)
            return
        }
        let elapsed = Date.now.timeIntervalSince(last.time)
        guard elapsed >= 0.5, done >= last.bytes else { return }
        let speed = Double(done - last.bytes) / elapsed
        speeds[id] = speeds[id].map { $0 * 0.7 + speed * 0.3 } ?? speed
        samples[id] = (.now, done)
    }

    private func discardRemains(of transfer: Transfer) {
        switch transfer.direction {
        case .download:
            try? FileManager.default.removeItem(at: Self.partialFile(for: transfer))
        case .upload:
            guard transfer.transferred > 0, let profile = library.profile(transfer.serverID) else { return }
            Task { [library] in
                guard let connection = try? await library.connect(to: profile) else { return }
                _ = try? await connection.run {
                    try $0.discardPartial(remotePath: transfer.remotePath, transferId: transfer.partialID)
                }
            }
        }
    }

    private func deleteOutgoingCopy(of transfer: Transfer) {
        guard transfer.direction == .upload, transfer.local.base == .outgoing else { return }
        try? FileManager.default.removeItem(at: transfer.local.url)
        // Then the folders it was alone in. Removing a folder that still has files is refused.
        var folder = transfer.local.url.deletingLastPathComponent()
        while LocalFile(folder).base == .outgoing, rmdir(folder.path) == 0 { folder.deleteLastPathComponent() }
    }

    /// Copies that no transfer needs, left behind when a selection was abandoned.
    private func deleteForgottenCopies() {
        let used = Set(transfers.filter { $0.local.base == .outgoing }.compactMap { $0.local.path.split(separator: "/").first.map(String.init) })
        for name in (try? FileManager.default.contentsOfDirectory(atPath: AppFolders.outgoing.path)) ?? [] where !used.contains(name) {
            try? FileManager.default.removeItem(at: AppFolders.outgoing.appending(path: name))
        }
    }

    private func closeSpare() {
        for connection in spare.values.joined() { connection.close() }
        spare = [:]
    }

    @discardableResult
    private func update(_ id: UUID, _ change: (inout Transfer) -> Void) -> Bool {
        guard let index = transfers.firstIndex(where: { $0.id == id }) else { return false }
        change(&transfers[index])
        return true
    }

    private func save() {
        guard let file else { return }
        let unfinished = transfers.filter { $0.state != .done }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(unfinished).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

struct FileFacts {
    let size: UInt64
    let modifiedAt: Int64?

    init(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        size = UInt64(values.fileSize ?? 0)
        modifiedAt = values.contentModificationDate.map { Int64($0.timeIntervalSince1970) }
    }
}

final class Reporter: TransferObserver {
    private let handler: @Sendable (UInt64, UInt64?) -> Void

    init(_ handler: @escaping @Sendable (UInt64, UInt64?) -> Void) {
        self.handler = handler
    }

    func progress(transferred: UInt64, total: UInt64?) {
        handler(transferred, total)
    }
}
