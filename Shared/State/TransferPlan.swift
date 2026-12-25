import Foundation

/// Files found for a transfer, before the user settles conflicts and it enters the queue.
struct TransferPlan: Identifiable, Sendable {
    struct Item: Sendable {
        let remotePath: String
        let local: URL
        let size: UInt64?
        let modifiedAt: Int64?
        /// The file that has this name now.
        let existing: FileVersion?

        var isTaken: Bool { existing != nil }
        var version: FileVersion { FileVersion(size: size, modifiedAt: modifiedAt) }
    }

    let id = UUID()
    let server: ServerProfile
    let direction: Transfer.Direction
    var items: [Item] = []
    /// Paths already used on the server in the folders this plan writes to.
    var taken: Set<String> = []

    var conflicts: [Item] { items.filter(\.isTaken) }

    var existingFiles: [ExistingFile] {
        conflicts.map { item in
            let path = direction == .upload ? item.remotePath : item.local.path
            return ExistingFile(id: path, name: (path as NSString).lastPathComponent, folder: (path as NSString).deletingLastPathComponent, new: item.version, old: item.existing ?? FileVersion())
        }
    }

    /// Adds a plan for the same server, so that one answer settles both.
    mutating func merge(_ other: TransferPlan) -> Bool {
        guard other.server.id == server.id, other.direction == direction else { return false }
        let target = { (item: Item) in other.direction == .upload ? item.remotePath : item.local.path }
        let new = Set(other.items.map(target))
        items = items.filter { !new.contains(target($0)) } + other.items
        taken.formUnion(other.taken)
        return true
    }

    /// Turns the plan into queue entries. Keeping both picks names that are free on both sides.
    func transfers(_ action: ExistingFileAction?) -> [Transfer] {
        var used = taken.union(items.map { direction == .upload ? $0.remotePath : $0.local.path })
        return items.compactMap { item in
            var (remote, local) = (item.remotePath, item.local)
            let outcome = item.existing.map { (action ?? .skip).outcome(new: item.version, old: $0) }
            if let outcome {
                switch outcome {
                case .skip: return nil
                case .replace: break
                case .keepBoth where direction == .upload:
                    let folder = remoteParent(path: remote)
                    let name = AppFolders.freeName((remote as NSString).lastPathComponent) { used.contains(Self.join(folder, $0)) }
                    remote = Self.join(folder, name)
                    used.insert(remote)
                case .keepBoth:
                    let folder = local.deletingLastPathComponent()
                    let name = AppFolders.freeName(local.lastPathComponent) {
                        let path = folder.appending(path: $0).path
                        return used.contains(path) || FileManager.default.fileExists(atPath: path)
                    }
                    local = folder.appending(path: name)
                    used.insert(local.path)
                }
            }
            return Transfer(
                serverID: server.id, serverName: server.displayName, direction: direction, remotePath: remote,
                local: LocalFile(local), total: item.size, modifiedAt: item.modifiedAt,
                replacesExisting: outcome == .replace, whenTaken: action
            )
        }
    }

    static func join(_ folder: String, _ name: String) -> String {
        folder == "/" ? "/\(name)" : "\(folder)/\(name)"
    }
}

extension RemoteBrowser {
    nonisolated private static let maxItems = 50_000

    /// Lists what an upload would send and creates the folders it needs.
    func planUpload(_ sources: [URL], to folder: String) async throws -> TransferPlan {
        let found = try await Task.detached { try Self.localFiles(sources) }.value
        let (server, items) = (profile, found)
        let (planned, names) = try await perform(tr("Przygotowanie wysyłania: \(fileCount(found.files.count))", "Preparing to upload \(fileCount(found.files.count))")) { session in
            let versions = { (folder: String) in
                Dictionary(try session.list(folder: folder).map { ($0.name, FileVersion(size: $0.size, modifiedAt: $0.modifiedAt)) }, uniquingKeysWith: { first, _ in first })
            }
            var taken = [folder: try versions(folder)]
            for path in items.folders {
                let remote = TransferPlan.join(folder, path)
                do {
                    try session.createFolder(path: remote)
                    taken[remote] = [:]
                } catch FiuuuError.AlreadyExists {
                    taken[remote] = try versions(remote)
                }
            }
            let planned = items.files.map { file in
                let remote = TransferPlan.join(folder, file.path)
                let existing = taken[remoteParent(path: remote)]?[(remote as NSString).lastPathComponent]
                return TransferPlan.Item(remotePath: remote, local: file.url, size: file.facts.size, modifiedAt: file.facts.modifiedAt, existing: existing)
            }
            return (planned, Set(taken.flatMap { folder, names in names.keys.map { TransferPlan.join(folder, $0) } }))
        }
        return TransferPlan(server: server, direction: .upload, items: planned, taken: names)
    }

    private struct LocalFiles: Sendable {
        var folders: [String] = []
        var files: [(path: String, url: URL, facts: FileFacts)] = []
    }

    nonisolated private static func localFiles(_ sources: [URL]) throws -> LocalFiles {
        var result = LocalFiles()
        var pending = sources.map { (url: $0, path: $0.lastPathComponent) }.reversed() as [(url: URL, path: String)]
        while let (url, path) = pending.popLast() {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            // Links could lead outside the chosen folder, and Finder's own files are of no use on a server.
            if values.isSymbolicLink == true || url.lastPathComponent == ".DS_Store" { continue }
            // Servers expect the composed form of accented letters.
            let remote = path.precomposedStringWithCanonicalMapping
            if values.isDirectory == true {
                result.folders.append(remote)
                let children = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
                pending += children.map { ($0, "\(path)/\($0.lastPathComponent)") }.sorted { $0.1 > $1.1 }
            } else {
                result.files.append((remote, url, try FileFacts(url)))
            }
            guard result.files.count + result.folders.count <= maxItems else { throw tooMany }
        }
        return result
    }

    nonisolated private static var tooMany: Error {
        FiuuuError.LocalFile(detail: tr("wybrano ponad \(maxItems) plików naraz", "more than \(maxItems) files were chosen at once"))
    }

    nonisolated private static func version(of file: URL) -> FileVersion? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let facts = try? FileFacts(file)
        return FileVersion(size: facts?.size, modifiedAt: facts?.modifiedAt)
    }

    /// Lists what a download would fetch into `folder` on this device.
    func planDownload(_ entries: [RemoteEntry], to folder: URL) async throws -> TransferPlan {
        let server = profile
        let items = try await perform(tr("Przygotowanie pobierania: \(itemCount(entries.count))", "Preparing to download \(itemCount(entries.count))")) { session in
            var items: [TransferPlan.Item] = []
            var pending = entries.map { ($0, folder, 0) }
            var folders = 0
            while let (entry, parent, depth) = pending.popLast() {
                let local = parent.appending(path: entry.name)
                if entry.isDirectory {
                    // A link inside a folder may lead back to it.
                    if depth > 0, entry.isSymlink { continue }
                    guard depth < 64 else { continue }
                    folders += 1
                    try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
                    pending += try session.list(folder: entry.path).map { ($0, local, depth + 1) }.reversed()
                } else {
                    items.append(.init(remotePath: entry.path, local: local, size: entry.size, modifiedAt: entry.modifiedAt, existing: Self.version(of: local)))
                }
                guard items.count + folders <= Self.maxItems else { throw Self.tooMany }
            }
            return items
        }
        return TransferPlan(server: server, direction: .download, items: items)
    }
}
