import Foundation

enum ProfileRepositoryError: Error {
    case unsupportedSchema
}

struct ProfileRepository {
    private let fileManager = FileManager.default

    private var fileURL: URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Fiuuu", isDirectory: true)
            .appendingPathComponent("servers.json", isDirectory: false)
    }

    func load() throws -> [ServerProfile] {
        let url = fileURL
        guard fileManager.fileExists(atPath: url.path) else { return [] }
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        return try JSONDecoder().decode([ServerProfile].self, from: data)
    }

    func save(_ profiles: [ServerProfile]) throws {
        let url = fileURL
        try fileManager.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(profiles)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
    }
}
