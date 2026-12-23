import Foundation

enum AppFolders {
    static let group = "group.com.mateuszbirecki.Fiuuu"

    /// Shared with the share extension on iOS.
    private static var shared: URL {
        #if os(iOS)
        if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) { return url }
        #endif
        return support
    }

    static var support: URL {
        URL.applicationSupportDirectory.appending(path: "Fiuuu", directoryHint: .isDirectory)
    }

    /// Settings the share extension has to know as well.
    static var defaults: UserDefaults {
        #if os(iOS)
        UserDefaults(suiteName: group) ?? .standard
        #else
        .standard
        #endif
    }

    static var servers: URL { shared.appending(path: "servers.json") }
    static var queue: URL { support.appending(path: "queue.json") }

    /// Copies of files waiting to be sent, so the originals can change or disappear.
    static var outgoing: URL { support.appending(path: "Outgoing", directoryHint: .isDirectory) }
    static var previews: URL { URL.temporaryDirectory.appending(path: "Preview", directoryHint: .isDirectory) }

    /// A folder for one short-lived copy, unreadable while the device is locked. Whatever a crash
    /// leaves behind is deleted at the next launch.
    static func makePreviewFolder() throws -> URL {
        let folder = previews.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        #if os(iOS)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        #else
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #endif
        return folder
    }

    /// On iOS this is the Fiuuu folder in the Files app.
    static var documents: URL { URL.documentsDirectory }

    /// A name that is free in `folder`: `photo.jpg`, `photo 2.jpg`, `photo 3.jpg`.
    static func freeName(_ name: String, isTaken: (String) -> Bool) -> String {
        guard isTaken(name) else { return name }
        let base = (name as NSString).deletingPathExtension
        let suffix = (name as NSString).pathExtension
        for number in 2... {
            let candidate = suffix.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(suffix)"
            if !isTaken(candidate) { return candidate }
        }
        return name
    }
}
