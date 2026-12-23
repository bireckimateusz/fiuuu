#if DEBUG
import Foundation

/// Sample servers for screenshots and interface tests. `-demo` starts with them; with
/// `-demo-server host:port` they connect to a real test server.
@MainActor
enum Demo {
    static func make() -> (ServerLibrary, TransferQueue, ActivityLog) {
        let library = ServerLibrary(file: nil, secrets: MemoryStore())
        let log = ActivityLog()
        #if os(iOS)
        // Files from an earlier test would bring up the question about replacing them.
        for file in (try? FileManager.default.contentsOfDirectory(at: AppFolders.documents, includingPropertiesForKeys: nil)) ?? [] {
            try? FileManager.default.removeItem(at: file)
        }
        #endif
        if !CommandLine.arguments.contains("-empty") {
            let address = UserDefaults.standard.string(forKey: "demo-server")?.split(separator: ":") ?? []
            let host = address.first.map(String.init) ?? "127.0.0.1"
            let port = address.dropFirst().first.flatMap { Int($0) } ?? 2222
            var sport = ServerProfile(name: "Agencja Sport", host: host, port: port, username: "anna")
            sport.id = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
            let blog = ServerProfile(name: "Blog", host: "blog.example.com", username: "www", signInMethod: .deviceKey)
            let old = ServerProfile(name: tr("Stary hosting", "Old hosting"), host: "ftp.example.com", port: 21, username: "klient", protocolType: .ftp, allowsPlainFTP: true)
            for profile in [sport, blog, old] {
                try? library.save(profile, secrets: NewSecrets(password: "tajne hasło"))
            }
            if let fingerprint = UserDefaults.standard.string(forKey: "demo-fingerprint") {
                try? library.trust(ServerIdentity(fingerprint: fingerprint, algorithm: "ssh-ed25519", problem: .firstContact), for: sport)
            }
        }
        return (library, TransferQueue(library: library, log: log, file: nil), log)
    }
}
#endif
