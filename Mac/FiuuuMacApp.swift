import SwiftUI

@main
struct FiuuuMacApp: App {
    @State private var app = AppModel()
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        // Every window has its own server. Windows can be merged into tabs by the system.
        WindowGroup(id: "main") {
            MainWindow(app: app)
                .modifier(LockCover(lock: app.lock))
                .onAppear { delegate.queue = app.queue }
        }
        .defaultSize(width: 1240, height: 800)
        .commands { MainCommands(isLocked: app.lock.isLocked) }

        Window(tr("Menedżer serwerów", "Server Manager"), id: "sites") {
            SiteManager(app: app)
                .modifier(LockCover(lock: app.lock))
        }
        .defaultSize(width: 760, height: 720)
        .keyboardShortcut("s", modifiers: [.command, .shift])

        Settings { MacSettings(app: app).modifier(LockCover(lock: app.lock)) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var queue: TransferQueue?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let queue, queue.activeCount > 0 else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = tr("Transfery jeszcze trwają", "Transfers are still running")
        alert.informativeText = tr("Fiuuu zapamięta, gdzie przerwano. Po uruchomieniu wznowisz je z kolejki.", "Fiuuu remembers where they stopped. You can resume them from the queue next time.")
        alert.addButton(withTitle: tr("Zakończ", "Quit"))
        alert.addButton(withTitle: tr("Nie zamykaj", "Keep Running"))
        guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        queue.suspend()
        return .terminateNow
    }
}

/// Menu commands act on the window in front.
struct MainCommands: Commands {
    let isLocked: Bool
    @FocusedValue(\.mainWindow) private var window
    @FocusedValue(\.paneActions) private var pane

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Divider()
            item(tr("Nowy folder…", "New Folder…"), pane?.newFolder).keyboardShortcut("n", modifiers: [.command, .shift])
            item(tr("Zmień nazwę…", "Rename…"), pane?.rename).keyboardShortcut(.f2, modifiers: [])
            item(tr("Edytuj plik na serwerze…", "Edit File on the Server…"), pane?.edit).keyboardShortcut("e")
            item(tr("Uprawnienia…", "Permissions…"), pane?.permissions).keyboardShortcut("i")
            item(tr("Usuń…", "Delete…"), pane?.delete).keyboardShortcut(.delete)
        }
        CommandGroup(replacing: .help) {
            Link(tr("Pomoc Fiuuu", "Fiuuu Help"), destination: URL(string: tr("https://finishot.win/pl/fiuuu/", "https://finishot.win/fiuuu/"))!)
        }
        CommandMenu(tr("Serwer", "Server")) {
            Button(tr("Odśwież", "Refresh")) { window?.refresh() }
                .keyboardShortcut("r")
                .disabled(isLocked)
            Button(tr("Rozłącz", "Disconnect")) { window?.disconnect() }
                .keyboardShortcut("d")
                .disabled(isLocked || window?.browser == nil)
        }
        CommandMenu(tr("Transfer", "Transfer")) {
            Button(tr("Wyślij zaznaczone", "Upload Selection")) { window?.uploadSelection() }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                .disabled(isLocked || window?.canUpload != true)
            Button(tr("Pobierz zaznaczone", "Download Selection")) { window?.downloadSelection() }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                .disabled(isLocked || window?.canDownload != true)
        }
    }
}

private extension MainCommands {
    func item(_ title: String, _ action: (() -> Void)?) -> some View {
        Button(title) { action?() }.disabled(isLocked || action == nil)
    }
}

extension KeyEquivalent {
    static let f2 = KeyEquivalent(Character(UnicodeScalar(NSF2FunctionKey)!))
    static let f5 = KeyEquivalent(Character(UnicodeScalar(NSF5FunctionKey)!))
}

/// A menu item has one shortcut. Refresh shows Command-R there and answers to F5 too, as in FileZilla.
struct ShortcutKeys: View {
    let window: WindowModel
    let isLocked: Bool

    var body: some View {
        Button("") { window.refresh() }
            .keyboardShortcut(.f5, modifiers: [])
            .disabled(isLocked)
            .opacity(0)
            .accessibilityHidden(true)
    }
}

private struct PaneActionsKey: FocusedValueKey {
    typealias Value = PaneActions
}

private struct MainWindowKey: FocusedValueKey {
    typealias Value = WindowModel
}

extension FocusedValues {
    var paneActions: PaneActions? {
        get { self[PaneActionsKey.self] }
        set { self[PaneActionsKey.self] = newValue }
    }
    var mainWindow: WindowModel? {
        get { self[MainWindowKey.self] }
        set { self[MainWindowKey.self] = newValue }
    }
}
