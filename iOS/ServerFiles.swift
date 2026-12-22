import SwiftUI

/// The open server: its folders, and on a wide screen also the files on this device.
struct ServerFiles: View {
    let app: AppModel
    let browser: RemoteBrowser
    let edit: () -> Void
    let showTransfers: () -> Void
    @State private var path: [String] = []
    @AppStorage("showsDevicePane") private var showsDevicePane = true
    @State private var available = 0.0
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.scenePhase) private var phase

    var body: some View {
        // Not an `inspector`: that one disappears when a folder opens.
        HStack(spacing: 0) {
            NavigationStack(path: $path) {
                content.navigationDestination(for: String.self) { folder($0) }
            }
            if hasRoomForPane, showsDevicePane {
                Divider()
                DevicePane(app: app).frame(width: min(420, available * 0.4))
            }
        }
        .onGeometryChange(for: Double.self) { $0.size.width } action: { available = $0 }
        .safeAreaInset(edge: .bottom) { ActiveTransferRow(queue: app.queue, open: showTransfers) }
        .identityQuestion(for: browser)
        .task { await browser.connect() }
        .onChange(of: browser.phase) { _, phase in if phase == .disconnected { path = [] } }
        .onChange(of: phase) { _, phase in
            if phase == .active { Task { await browser.refreshAfterBreak(path.last ?? browser.startFolder) } }
        }
    }

    /// The server keeps at least as much room as the files on this device.
    private var hasRoomForPane: Bool { width == .regular && available >= 800 }

    @ViewBuilder private var content: some View {
        switch browser.phase {
        case .ready:
            folder(browser.startFolder)
        case .failed(let message) where browser.listings.isEmpty:
            ContentUnavailableView {
                Label(tr("Nie połączono", "Not connected"), systemImage: "bolt.horizontal.circle")
            } description: {
                Text(message)
            } actions: {
                Button(tr("Połącz ponownie", "Connect Again")) { Task { await browser.connect() } }.buttonStyle(.mainAction)
                Button(tr("Dane serwera", "Server Details"), action: edit).frame(minHeight: 44)
            }
            .navigationTitle(browser.profile.displayName)
        case .disconnected:
            ContentUnavailableView {
                Label(tr("Rozłączono", "Disconnected"), systemImage: "bolt.horizontal.circle")
            } actions: {
                Button(tr("Połącz", "Connect")) { Task { await browser.connect() } }.buttonStyle(.mainAction)
            }
            .navigationTitle(browser.profile.displayName)
        case .idle where browser.listings.isEmpty, .connecting where browser.listings.isEmpty:
            VStack(spacing: 12) {
                ProgressView()
                Text(tr("Łączenie z \(browser.profile.host)…", "Connecting to \(browser.profile.host)…")).foregroundStyle(.secondary)
            }
            .navigationTitle(browser.profile.displayName)
        default:
            folder(browser.startFolder)
        }
    }

    private func folder(_ folder: String) -> some View {
        RemoteFolder(app: app, browser: browser, folder: folder, isTop: folder == browser.startFolder, replacePath: { path = [$0] }, devicePane: hasRoomForPane ? $showsDevicePane : nil)
    }
}

/// The transfer that runs now, above the tab bar, or what still waits to be resumed. Tapping it opens the queue.
struct ActiveTransferRow: View {
    let queue: TransferQueue
    let open: () -> Void

    var body: some View {
        if let transfer = queue.current {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label(transfer.name.shown, systemImage: transfer.direction == .upload ? "arrow.up" : "arrow.down")
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        if queue.activeCount > 1 { Text(tr("i jeszcze \(queue.activeCount - 1)", "and \(queue.activeCount - 1) more")).foregroundStyle(.secondary) }
                    }
                    .font(.subheadline)
                    ProgressView(value: transfer.fraction ?? 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(tr("Otwiera listę transferów", "Opens the list of transfers"))
        } else if queue.pausedCount > 0 {
            HStack {
                Button(action: open) {
                    IconText(tr("Wstrzymano: \(fileCount(queue.pausedCount))", "Paused: \(fileCount(queue.pausedCount))"), "pause.fill")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint(tr("Otwiera listę transferów", "Opens the list of transfers"))
                Button(tr("Wznów", "Resume")) { queue.resumeAll(includingFailed: false) }.frame(minHeight: 44)
            }
            .font(.subheadline)
            .padding(.horizontal, 16)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
        }
    }
}
