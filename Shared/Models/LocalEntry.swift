import Foundation

struct LocalEntry: Identifiable, Hashable {
    let url: URL
    let name: String
    let isDirectory: Bool
    let size: UInt64?
    let modified: Date?

    var id: URL { url }

    /// Hidden files are shown, because `.htaccess` and `.env` are a common reason to use a client.
    static func list(_ folder: URL) throws -> [LocalEntry] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey]
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))
            .filter { !$0.lastPathComponent.hasPrefix(".fiuuu-") && $0.lastPathComponent != ".DS_Store" }
            .map { url in
                let values = try? url.resourceValues(forKeys: keys)
                let isDirectory = values?.isDirectory ?? false
                return LocalEntry(
                    url: url.standardizedFileURL, name: url.lastPathComponent, isDirectory: isDirectory,
                    size: isDirectory ? nil : values?.fileSize.map(UInt64.init), modified: values?.contentModificationDate
                )
            }
            .sorted { ($0.isDirectory ? 0 : 1, $0.name.lowercased()) < ($1.isDirectory ? 0 : 1, $1.name.lowercased()) }
    }
}
