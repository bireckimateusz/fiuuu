import SwiftUI

struct LockScreen: View {
    let lock: AppLock

    var body: some View {
        VStack(spacing: 24) {
            Image("FiuuuMark").resizable().scaledToFit().frame(width: 88, height: 88).accessibilityHidden(true)
            Text(tr("Fiuuu jest zablokowane", "Fiuuu is locked")).font(.title3)
            Button(tr("Odblokuj", "Unlock")) { Task { await lock.unlock() } }
                .buttonStyle(.mainAction)
                .disabled(lock.isChecking)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background()
        .task { await lock.unlock() }
    }
}

/// Covers the content while the app is locked, and in the app switcher.
struct LockCover: ViewModifier {
    let lock: AppLock
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(!lock.isLocked)
            .accessibilityHidden(lock.isLocked)
            .overlay {
                if lock.isLocked {
                    LockScreen(lock: lock)
                } else if hidesContent {
                    Rectangle().fill(.background).ignoresSafeArea()
                }
            }
            .onChange(of: phase) { _, phase in
                switch phase {
                case .background: lock.didLeave()
                case .active: lock.didReturn()
                default: break
                }
            }
    }

    private var hidesContent: Bool {
        #if os(iOS)
        phase != .active && AppLock.isOn && !lock.isChecking
        #else
        false
        #endif
    }
}
