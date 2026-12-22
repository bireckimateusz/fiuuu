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

/// Covers one window or the share extension while the app is locked. On iPhone and iPad the app
/// itself uses `AppCover`, which also lies above open sheets.
struct LockCover: ViewModifier {
    let lock: AppLock

    func body(content: Content) -> some View {
        content
            .disabled(lock.isLocked)
            .allowsHitTesting(!lock.isLocked)
            .accessibilityHidden(lock.isLocked)
            .overlay { if lock.isLocked { LockScreen(lock: lock) } }
            #if os(macOS)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in lock.didLeave() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in lock.didReturn() }
            .onChange(of: lock.isLocked) { SheetCover.update(lock) }
            #endif
    }
}

#if os(macOS)
/// An open sheet is a window of its own, so the cover of its parent does not hide it.
private final class SheetCover: NSHostingView<LockScreen> {
    static func update(_ lock: AppLock) {
        for window in NSApp.windows where window.sheetParent != nil {
            guard let content = window.contentView else { continue }
            let covers = content.subviews.filter { $0 is SheetCover }
            if !lock.isLocked {
                covers.forEach { $0.removeFromSuperview() }
            } else if covers.isEmpty {
                let cover = SheetCover(rootView: LockScreen(lock: lock))
                cover.frame = content.bounds
                cover.autoresizingMask = [.width, .height]
                content.addSubview(cover)
                window.makeFirstResponder(cover)
            }
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) ?? (frame.contains(point) ? self : nil) }
    override func isAccessibilityModal() -> Bool { true }
}
#endif
