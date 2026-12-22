import Foundation

/// One signed-in session. Its blocking calls run in order on a queue of their own.
final class Connection: @unchecked Sendable {
    private let session: RemoteSession
    private let queue = DispatchQueue(label: "Fiuuu.connection", qos: .userInitiated)
    let home: String

    private init(_ session: RemoteSession) {
        self.session = session
        home = session.home()
    }

    static func open(_ address: ServerAddress, _ credential: Credential) async throws -> Connection {
        let boxed = Unchecked(credential)
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result {
                    Connection(try RemoteSession.connect(address: address, credential: boxed.value))
                })
            }
        }
    }

    func run<Value: Sendable>(_ work: @escaping @Sendable (RemoteSession) throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [session] in
                continuation.resume(with: Result { try work(session) })
            }
        }
    }

    /// Stops whatever is running; that call then fails with `Cancelled`.
    func close() {
        DispatchQueue.global(qos: .utility).async { [session] in session.disconnect() }
    }

    deinit { close() }
}

private struct Unchecked<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

extension ServerLibrary {
    /// Opens a connection with the saved secret. The server has to prove its identity first.
    func connect(to profile: ServerProfile) async throws -> Connection {
        guard profile.protocolType != .ftp || profile.allowsPlainFTP else { throw AppError.plainFTPNotAllowed }
        let address = ServerAddress(
            protocol: profile.protocolType.core,
            host: profile.host,
            port: UInt16(clamping: profile.port),
            username: profile.username,
            trustedFingerprint: try trustedFingerprint(for: profile)
        )
        return try await Connection.open(address, credential(for: profile))
    }
}

extension Error {
    /// The same request has a chance of working a moment later.
    var isTemporary: Bool {
        switch self as? FiuuuError {
        case .HostUnreachable, .TimedOut, .ConnectionLost: true
        default: false
        }
    }

    var identityQuestion: IdentityQuestion? {
        switch self as? FiuuuError {
        case .IdentityUnknown(let identity): IdentityQuestion(identity: identity, isChange: false)
        case .IdentityChanged(let identity): IdentityQuestion(identity: identity, isChange: true)
        default: nil
        }
    }
}

/// A server identity the user has to approve or refuse.
struct IdentityQuestion: Equatable, Identifiable {
    let identity: ServerIdentity
    let isChange: Bool
    var id: String { identity.fingerprint }
}
