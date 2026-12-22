import Foundation
import Observation

/// Everything the windows and screens share.
@MainActor
@Observable
final class AppModel {
    let library: ServerLibrary
    let queue: TransferQueue
    let log: ActivityLog
    let sync: ServerSync?
    let lock: AppLock
    /// A server chosen in another window; the front file window opens it.
    var requestedServer: ServerProfile?
    @ObservationIgnored private var browsers: [UUID: RemoteBrowser] = [:]

    init() {
        #if DEBUG
        if CommandLine.arguments.contains("-demo") {
            (library, queue, log) = Demo.make()
            sync = nil
            lock = AppLock(startsLocked: false)
            return
        }
        #endif
        library = ServerLibrary()
        log = ActivityLog()
        queue = TransferQueue(library: library, log: log)
        sync = ServerSync(library: library)
        lock = AppLock()
        try? FileManager.default.removeItem(at: AppFolders.previews)
    }

    /// One shared browser per server, so its connection and listings survive navigation.
    func browser(for profile: ServerProfile) -> RemoteBrowser {
        if let known = browsers[profile.id] { return known }
        let browser = RemoteBrowser(profile: profile, library: library, log: log)
        browsers[profile.id] = browser
        return browser
    }

    /// Adds the servers from a FileZilla file and returns how many there were.
    func importFileZilla(_ data: Data) throws -> Int {
        let servers = try FileZillaImport.read(data)
        for server in servers {
            try library.save(server.profile, secrets: NewSecrets(password: server.password))
        }
        return servers.count
    }

    /// Ends the session after a server was edited or removed.
    func forget(_ id: UUID) {
        browsers.removeValue(forKey: id)?.disconnect()
    }
}
