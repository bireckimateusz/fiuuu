import LocalAuthentication
import Observation
import SwiftUI

/// Hides the app behind Face ID, Touch ID or the device passcode.
@MainActor
@Observable
final class AppLock {
    private(set) var isLocked: Bool
    private(set) var isChecking = false
    private var leftAt: Date?

    /// Coming back within a minute does not ask again, so picking a photo elsewhere is painless.
    private let grace: TimeInterval = 60

    /// Kept in the keychain, where other programs cannot switch the lock off.
    private(set) var isOn: Bool
    private static let account = "appLock"

    #if os(iOS)
    private static let isOnByDefault = true
    #else
    private static let isOnByDefault = false
    #endif

    /// Without a passcode there is nothing to ask for, and locking would shut the owner out.
    static var isPossible: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    init(startsLocked: Bool? = nil) {
        let saved = try? Keychain.read(Self.account, in: .device)
        let isOn = saved.map { $0 == Data([1]) } ?? Self.isOnByDefault
        self.isOn = isOn
        isLocked = startsLocked ?? (isOn && Self.isPossible)
    }

    func didLeave() {
        if leftAt == nil { leftAt = .now }
    }

    func didReturn() {
        if let leftAt, Date.now.timeIntervalSince(leftAt) > grace, isOn, Self.isPossible {
            isLocked = true
        }
        leftAt = nil
    }

    func unlock() async {
        guard isLocked, !isChecking else { return }
        if await isOwner(tr("Odblokuj dostęp do swoich serwerów.", "Unlock access to your servers.")) { isLocked = false }
    }

    /// Turning the lock off takes the same proof as opening it.
    func setOn(_ on: Bool) async throws {
        guard on != isOn, !isLocked, !isChecking else { return }
        if !on {
            guard await isOwner(tr("Wyłącz blokadę Fiuuu.", "Turn off the Fiuuu lock.")) else { return }
        }
        try Keychain.write(Data([on ? 1 : 0]), Self.account, in: .device)
        isOn = on
    }

    private func isOwner(_ reason: String) async -> Bool {
        guard Self.isPossible else { return true }
        isChecking = true
        defer { isChecking = false }
        return (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true
    }
}
