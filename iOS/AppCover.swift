import SwiftUI
import UIKit

/// Hides the app while it is locked and in the app switcher. The cover is a window above
/// everything else, because sheets and alerts are drawn over any view of the app.
struct AppCover: ViewModifier {
    let lock: AppLock
    @Environment(\.scenePhase) private var phase
    @State private var window = CoverWindow()

    enum Cover { case none, blank, lockScreen }

    private var cover: Cover {
        if lock.isLocked { return .lockScreen }
        return phase != .active && lock.isOn && !lock.isChecking ? .blank : .none
    }

    func body(content: Content) -> some View {
        content
            // Seen for a moment at launch, before the window is there.
            .overlay { if lock.isLocked { Rectangle().fill(.background).ignoresSafeArea() } }
            .background { SceneReader { window.scene = $0; window.show(cover, lock) } }
            .onChange(of: cover) { window.show(cover, lock) }
            .onChange(of: phase) { _, phase in
                switch phase {
                case .background: lock.didLeave()
                case .active: lock.didReturn()
                default: break
                }
            }
    }
}

/// Without this the cover takes the keyboard when the app starts and does not give it back.
private final class CoverUIWindow: UIWindow {
    override var canBecomeKey: Bool { false }
}

@MainActor
private final class CoverWindow {
    weak var scene: UIWindowScene?
    private var window: UIWindow?
    private var shown = AppCover.Cover.none

    func show(_ cover: AppCover.Cover, _ lock: AppLock) {
        guard cover != shown, let scene else { return }
        shown = cover
        guard cover != .none else {
            window?.isHidden = true
            window = nil
            if scene.keyWindow == nil { scene.windows.first { !$0.isHidden }?.makeKey() }
            return
        }
        if cover == .lockScreen { scene.windows.forEach { $0.endEditing(true) } }
        let window = window ?? CoverUIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = cover == .lockScreen
            ? UIHostingController(rootView: LockScreen(lock: lock))
            : UIHostingController(rootView: Rectangle().fill(.background).ignoresSafeArea())
        window.accessibilityViewIsModal = true
        window.isHidden = false
        self.window = window
    }
}

private struct SceneReader: UIViewRepresentable {
    let found: (UIWindowScene) -> Void

    func makeUIView(context: Context) -> Reader { Reader(found) }
    func updateUIView(_ view: Reader, context: Context) {}

    final class Reader: UIView {
        private let found: (UIWindowScene) -> Void

        init(_ found: @escaping (UIWindowScene) -> Void) {
            self.found = found
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let scene = window?.windowScene { found(scene) }
        }
    }
}
