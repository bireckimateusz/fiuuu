import Foundation

enum ServerProtocol: String, Codable, CaseIterable, Identifiable, Sendable {
    case sftp, ftpsExplicit, ftpsImplicit, ftp

    var id: Self { self }

    var title: String {
        switch self {
        case .sftp: "SFTP"
        case .ftpsExplicit: "FTPS"
        case .ftpsImplicit: tr("FTPS (niejawny)", "FTPS (implicit)")
        case .ftp: "FTP"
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

    var core: TransferProtocol {
        switch self {
        case .sftp: .sftp
        case .ftpsExplicit: .ftpsExplicit
        case .ftpsImplicit: .ftpsImplicit
        case .ftp: .ftp
        }
    }
}

enum SignInMethod: String, Codable, CaseIterable, Identifiable, Sendable {
    case password, privateKey, deviceKey

    var id: Self { self }

    var title: String {
        switch self {
        case .password: tr("Hasło", "Password")
        case .privateKey: tr("Klucz SSH z pliku", "SSH key from a file")
        case .deviceKey: tr("Klucz tego urządzenia", "This device’s key")
        }
    }
}

/// What the app remembers about a server. Secrets and the trusted identity are in the keychain.
struct ServerProfile: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name = ""
    var host = ""
    var port = ServerProtocol.sftp.defaultPort
    var username = ""
    var protocolType = ServerProtocol.sftp
    var signInMethod = SignInMethod.password
    /// Empty means the folder the server opens by itself.
    var startFolder = ""
    /// The user read the warning about unencrypted FTP for this server.
    var allowsPlainFTP = false
    /// Upload under the final name, for agency servers that forbid renaming.
    var writesDirectly = false
    var updatedAt = Date.now

    var displayName: String { name.isEmpty ? host : name }

    var address: String {
        port == protocolType.defaultPort ? "\(username)@\(host)" : "\(username)@\(host):\(port)"
    }

    /// A remembered server identity belongs to this place only.
    var endpoint: String { "\(protocolType.rawValue)://\(host.lowercased()):\(port)" }

    /// A password or key also belongs to one user. Changing FTPS to FTP, here or on another
    /// device, must never send an old password without encryption.
    var account: String { "\(username)@\(endpoint)" }

    var isComplete: Bool {
        !host.trimmingCharacters(in: .whitespaces).isEmpty && !username.isEmpty && (1...65_535).contains(port)
    }
}
