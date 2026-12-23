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

    /// Adds the servers from a FileZilla file, except those already on the list.
    func importFileZilla(_ data: Data) throws -> FileZillaImport.Result {
        var result = FileZillaImport.Result()
        for server in try FileZillaImport.read(data) {
            let isKnown = library.profiles.contains {
                $0.account == server.profile.account && $0.protocolType == server.profile.protocolType && $0.startFolder == server.profile.startFolder
            }
            if isKnown {
                result.known += 1
                continue
            }
            try library.save(server.profile, secrets: NewSecrets(password: server.password))
            result.added += 1
            if server.password?.isEmpty ?? true { result.withoutPassword += 1 }
        }
        return result
    }

    /// Ends the session after a server was edited or removed.
    func forget(_ id: UUID) {
        browsers.removeValue(forKey: id)?.disconnect()
    }
}
