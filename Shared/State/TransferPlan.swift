import Foundation

/// What to do with files whose names are already taken.
enum ConflictChoice { case replace, keepBoth, skip }

/// Files found for a transfer, before the user settles conflicts and it enters the queue.
struct TransferPlan: Identifiable, Sendable {
    struct Item: Sendable {
        let remotePath: String
        let local: URL
        let size: UInt64?
        let modifiedAt: Int64?
        let isTaken: Bool
    }

    let id = UUID()
    let server: ServerProfile
    let direction: Transfer.Direction
    var items: [Item] = []
    /// Paths already used on the server in the folders this plan writes to.
    var taken: Set<String> = []

    var conflicts: [Item] { items.filter(\.isTaken) }

    /// Turns the plan into queue entries. Keeping both picks names that are free on both sides.
    func transfers(_ choice: ConflictChoice) -> [Transfer] {
        var used = taken.union(items.map { direction == .upload ? $0.remotePath : $0.local.path })
        return items.compactMap { item in
            var (remote, local) = (item.remotePath, item.local)
            if item.isTaken {
                switch choice {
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
                replacesExisting: item.isTaken && choice == .replace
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
            var taken: [String: Set<String>] = [folder: Set(try session.list(folder: folder).map(\.name))]
            for path in items.folders {
                let remote = TransferPlan.join(folder, path)
                do {
                    try session.createFolder(path: remote)
                    taken[remote] = []
                } catch FiuuuError.AlreadyExists {
                    taken[remote] = Set(try session.list(folder: remote).map(\.name))
                }
            }
            let planned = items.files.map { file in
                let remote = TransferPlan.join(folder, file.path)
                let isTaken = taken[remoteParent(path: remote)]?.contains((remote as NSString).lastPathComponent) ?? false
                return TransferPlan.Item(remotePath: remote, local: file.url, size: file.facts.size, modifiedAt: file.facts.modifiedAt, isTaken: isTaken)
            }
            return (planned, Set(taken.flatMap { folder, names in names.map { TransferPlan.join(folder, $0) } }))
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
                    items.append(.init(remotePath: entry.path, local: local, size: entry.size, modifiedAt: entry.modifiedAt, isTaken: FileManager.default.fileExists(atPath: local.path)))
                }
                guard items.count + folders <= Self.maxItems else { throw Self.tooMany }
            }
            return items
        }
        return TransferPlan(server: server, direction: .download, items: items)
    }
}
