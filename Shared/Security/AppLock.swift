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

    static let settingKey = "appLock"

    #if os(iOS)
    static let isOnByDefault = true
    #else
    static let isOnByDefault = false
    #endif

    static var isOn: Bool {
        AppFolders.defaults.object(forKey: settingKey) as? Bool ?? isOnByDefault
    }

    /// Without a passcode there is nothing to ask for, and locking would shut the owner out.
    static var isPossible: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    init(startsLocked: Bool? = nil) {
        isLocked = startsLocked ?? (Self.isOn && Self.isPossible)
    }

    func didLeave() {
        if leftAt == nil { leftAt = .now }
    }

    func didReturn() {
        if let leftAt, Date.now.timeIntervalSince(leftAt) > grace, Self.isOn, Self.isPossible {
            isLocked = true
        }
        leftAt = nil
    }

    func unlock() async {
        guard isLocked, !isChecking else { return }
        guard Self.isPossible else {
            isLocked = false
            return
        }
        isChecking = true
        defer { isChecking = false }
        let reason = tr("Odblokuj dostęp do swoich serwerów.", "Unlock access to your servers.")
        if (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true {
            isLocked = false
        }
    }
}
