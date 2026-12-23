import SwiftUI

/// The folders of the open server.
struct ServerFiles: View {
    let app: AppModel
    @Bindable var browser: RemoteBrowser
    let edit: () -> Void
    /// Only where there is room for the files on this device.
    let devicePane: Binding<Bool>?

    var body: some View {
        NavigationStack(path: $browser.path) {
            content.navigationDestination(for: String.self) { folder($0) }
        }
        .task { await browser.connect() }
    }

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
        RemoteFolder(app: app, browser: browser, folder: folder, isTop: folder == browser.startFolder, replacePath: { browser.path = [$0] }, devicePane: devicePane)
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
