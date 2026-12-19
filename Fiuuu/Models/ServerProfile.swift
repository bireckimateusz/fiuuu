import Foundation

enum ServerProtocol: String, Codable, CaseIterable, Identifiable, Hashable {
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

enum ServerAuthentication: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case password
    case privateKey

    var id: String { rawValue }
}

struct ServerProfile: Codable, Hashable, Identifiable {
    var id: UUID
    var name: String
    var host: String
    var port: Int
    var username: String
    var protocolType: ServerProtocol
    var authenticationMethod: ServerAuthentication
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
        authenticationMethod: ServerAuthentication = .password,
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
        self.authenticationMethod = authenticationMethod
        self.remotePath = remotePath.isEmpty ? "/" : remotePath
        self.ftpConsentRecorded = ftpConsentRecorded
        self.pinnedHostKeyFingerprint = pinnedHostKeyFingerprint
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case host
        case port
        case username
        case protocolType
        case authenticationMethod
        case remotePath
        case ftpConsentRecorded
        case pinnedHostKeyFingerprint
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        host = try container.decode(String.self, forKey: .host)
        port = try container.decode(Int.self, forKey: .port)
        username = try container.decode(String.self, forKey: .username)
        protocolType = try container.decode(ServerProtocol.self, forKey: .protocolType)
        authenticationMethod = try container.decodeIfPresent(ServerAuthentication.self, forKey: .authenticationMethod) ?? .password
        remotePath = try container.decode(String.self, forKey: .remotePath)
        ftpConsentRecorded = try container.decode(Bool.self, forKey: .ftpConsentRecorded)
        pinnedHostKeyFingerprint = try container.decodeIfPresent(String.self, forKey: .pinnedHostKeyFingerprint)
    }
}
