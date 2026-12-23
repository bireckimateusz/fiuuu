import PhotosUI
import SwiftUI

/// Copies chosen files into the app, so the transfer survives after the picker closes and
/// the originals move. On the same disk a copy takes no space.
enum OutgoingFiles {
    nonisolated static func copy(_ urls: [URL]) throws -> [URL] {
        let folder = try newFolder()
        return try urls.map { url in
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
            var failure: Error?
            var result: URL?
            var coordination: NSError?
            // Files from iCloud Drive and other providers are fetched here.
            NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordination) { source in
                do { result = try place(source, in: folder) } catch { failure = error }
            }
            if let error = failure ?? coordination { throw FiuuuError.LocalFile(detail: error.localizedDescription) }
            guard let result else { throw FiuuuError.LocalFile(detail: url.lastPathComponent) }
            return result
        }
    }

    static func copy(_ items: [PhotosPickerItem]) async throws -> [URL] {
        let folder = try newFolder()
        var files: [URL] = []
        for item in items {
            guard let picked = try await item.loadTransferable(type: PickedMedia.self) else { throw FiuuuError.Unsupported }
            let name = AppFolders.freeName(picked.url.lastPathComponent) { FileManager.default.fileExists(atPath: folder.appending(path: $0).path) }
            let target = folder.appending(path: name)
            try FileManager.default.moveItem(at: picked.url, to: target)
            try? FileManager.default.removeItem(at: picked.url.deletingLastPathComponent())
            files.append(target)
        }
        return files
    }

    nonisolated static func newFolder() throws -> URL {
        let folder = AppFolders.outgoing.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var root = AppFolders.outgoing
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
        return folder
    }

    nonisolated static func place(_ source: URL, in folder: URL) throws -> URL {
        let name = AppFolders.freeName(source.lastPathComponent) { FileManager.default.fileExists(atPath: folder.appending(path: $0).path) }
        let target = folder.appending(path: name)
        try FileManager.default.copyItem(at: source, to: target)
        return target
    }
}

/// A photo or video in its original format, with its original name.
private struct PickedMedia: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { try PickedMedia(url: OutgoingFiles.place($0.file, in: OutgoingFiles.newFolder())) }
        FileRepresentation(importedContentType: .image) { try PickedMedia(url: OutgoingFiles.place($0.file, in: OutgoingFiles.newFolder())) }
    }
}
