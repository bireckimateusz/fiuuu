import SwiftUI
import UniformTypeIdentifiers

/// What a drag from a server list carries. Only this app understands it.
struct RemoteDrag: Codable, Transferable {
    struct Entry: Codable {
        let name: String
        let path: String
        let isDirectory: Bool
        let size: UInt64?
        let modifiedAt: Int64?
    }

    let serverID: UUID
    let items: [Entry]

    init(_ entries: [RemoteEntry], from server: ServerProfile) {
        serverID = server.id
        items = entries.map { Entry(name: $0.name, path: $0.path, isDirectory: $0.isDirectory, size: $0.size, modifiedAt: $0.modifiedAt) }
    }

    var entries: [RemoteEntry] {
        items.map { RemoteEntry(name: $0.name, path: $0.path, isDirectory: $0.isDirectory, isSymlink: false, size: $0.size, modifiedAt: $0.modifiedAt, permissions: nil) }
    }

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .fiuuuRemoteItems)
    }
}

extension UTType {
    static let fiuuuRemoteItems = UTType(exportedAs: "com.mateuszbirecki.fiuuu.remote-items")
}
