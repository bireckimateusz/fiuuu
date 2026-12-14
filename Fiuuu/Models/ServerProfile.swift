import Foundation

enum ServerProtocol: String, Codable, CaseIterable, Identifiable {
    case sftp
    case ftpsExplicit
    case ftpsImplicit
    case ftp

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sftp: Copy.protocolSFTP
        case .ftpsExplicit: Copy.protocolFTPS
        case .ftpsImplicit: Copy.protocolFTPSImplicit
        case .ftp: Copy.protocolFTP
        }
    }

    var defaultPort: Int {
        switch self {
        case .sftp: 22
        case .ftpsExplicit, .ftp: 21
        case .ftpsImplicit: 990
        }
    }

    var isEncrypted: Bool { self != .ftp }

    var symbol: String {
        switch self {
        case .sftp: "key.horizontal.fill"
        case .ftpsExplicit, .ftpsImplicit: "lock.shield.fill"
        case .ftp: "exclamationmark.triangle.fill"
        }
    }
}

struct ServerProfile: Codable, Hashable, Identifiable {
    var id: UUID
    var name: String
    var host: String
    var port: Int
    var username: String
    var protocolType: ServerProtocol
    var remotePath: String
    var ftpConsentRecorded: Bool
    var pinnedHostKeyFingerprint: String?

    init(
        id: UUID = UUID(),
        name: String,
        host: String,
        port: Int,
        username: String,
        protocolType: ServerProtocol,
        remotePath: String,
        ftpConsentRecorded: Bool,
        pinnedHostKeyFingerprint: String? = nil
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.username = username
        self.protocolType = protocolType
        self.remotePath = remotePath.isEmpty ? "/" : remotePath
        self.ftpConsentRecorded = ftpConsentRecorded
        self.pinnedHostKeyFingerprint = pinnedHostKeyFingerprint
    }
}