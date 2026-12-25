import Foundation

struct Transfer: Codable, Identifiable, Equatable, Sendable {
    enum Direction: String, Codable, Sendable { case upload, download }

    enum State: Codable, Equatable, Sendable {
        case waiting, running, paused, done
        case failed(String)
    }

    var id = UUID()
    let serverID: UUID
    let serverName: String
    let direction: Direction
    /// Changes when the user keeps both files and this one gets a number.
    var remotePath: String
    var local: LocalFile
    var total: UInt64?
    /// Time of the source file, given to the copy.
    var modifiedAt: Int64?
    var replacesExisting = false
    /// The upload stopped because its name was taken after all. Optional, because older saved queues lack it.
    var isNameTaken: Bool?
    /// What the user wants when the name turns out to be taken. Nil means ask.
    var whenTaken: ExistingFileAction?
    /// The file that took the name, for the question.
    var existing: FileVersion?
    var transferred: UInt64 = 0
    var state = State.waiting
    /// Names the partial file. A changed source gets a new one, so old bytes are never mixed in.
    var partialID = UUID().uuidString.replacingOccurrences(of: "-", with: "")

    var name: String { (remotePath as NSString).lastPathComponent }
    var folder: String { remoteParent(path: remotePath) }
    var version: FileVersion { FileVersion(size: total, modifiedAt: modifiedAt) }
    var existingFile: ExistingFile { ExistingFile(id: id.uuidString, name: name, folder: folder, new: version, old: existing ?? FileVersion()) }

    var fraction: Double? {
        guard let total, total > 0 else { return state == .done ? 1 : nil }
        return min(1, Double(transferred) / Double(total))
    }

    func hasSameTarget(as other: Transfer) -> Bool {
        guard direction == other.direction else { return false }
        return direction == .upload ? serverID == other.serverID && remotePath == other.remotePath : local == other.local
    }

    var isActive: Bool { state == .waiting || state == .running }
    var isFailed: Bool { if case .failed = state { true } else { false } }
    var isFinished: Bool { state == .done || isFailed }
}

/// A file the queue can find again after a restart. On iOS the container moves between
/// launches, so paths inside it are kept relative.
struct LocalFile: Codable, Equatable, Sendable {
    enum Base: String, Codable, Sendable { case outgoing, documents, absolute }

    let base: Base
    let path: String

    init(_ url: URL) {
        let path = url.standardizedFileURL.path
        for (base, folder) in [(Base.outgoing, AppFolders.outgoing), (.documents, AppFolders.documents)] {
            let prefix = folder.standardizedFileURL.path + "/"
            if path.hasPrefix(prefix) {
                self.base = base
                self.path = String(path.dropFirst(prefix.count))
                return
            }
        }
        base = .absolute
        self.path = path
    }

    var url: URL {
        switch base {
        case .outgoing: AppFolders.outgoing.appending(path: path)
        case .documents: AppFolders.documents.appending(path: path)
        case .absolute: URL(filePath: path)
        }
    }
}
