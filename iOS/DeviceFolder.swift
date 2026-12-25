import QuickLook
import SwiftUI

/// The Downloads tab.
struct DownloadsScreen: View {
    let app: AppModel

    var body: some View {
        NavigationStack {
            DeviceFolder(app: app, folder: AppFolders.documents)
                .navigationTitle(tr("Pobrane", "Downloads"))
                .navigationDestination(for: URL.self) {
                    DeviceFolder(app: app, folder: $0)
                        .navigationTitle($0.lastPathComponent)
                        .navigationBarTitleDisplayMode(.inline)
                }
        }
    }
}

/// The same files beside an open server on a wide iPad.
struct DevicePane: View {
    let app: AppModel
    @State private var path: [URL] = []

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                if !path.isEmpty {
                    Button(tr("Wróć", "Back"), systemImage: "chevron.left") { path.removeLast() }
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                }
                Text(path.last?.lastPathComponent ?? tr("Pobrane", "Downloads")).font(.headline).lineLimit(1).truncationMode(.middle)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("DevicePane")
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .padding(.leading, path.isEmpty ? 16 : 4)
            DeviceFolder(app: app, folder: path.last ?? AppFolders.documents, openInPane: { path.append($0) }).id(path.last)
        }
    }
}

/// Files downloaded to this device. The same folder is visible in the Files app.
struct DeviceFolder: View {
    let app: AppModel
    let folder: URL
    /// Set beside a server, where the navigation belongs to the server's folders.
    var openInPane: ((URL) -> Void)?
    @State private var entries: [LocalEntry] = []
    @State private var previewed: URL?
    @State private var renamed: LocalEntry?
    @State private var deleted: LocalEntry?
    @State private var name = ""
    @State private var problem: Problem?
    @State private var plans: [TransferPlan] = []

    var body: some View {
        List {
            if entries.isEmpty {
                ContentUnavailableView(tr("Brak plików", "No files"), systemImage: "arrow.down.circle", description: Text(tr("Tu trafiają pliki pobrane z serwerów. Znajdziesz je też w aplikacji Pliki.", "Files downloaded from your servers appear here. They are also in the Files app.")))
                    .emptyFolderRow()
                    .dropDestination(for: RemoteDrag.self) { drags, _ in
                        download(drags)
                        return true
                    }
            }
            ForEach(entries) { entry in
                row(entry)
                    .swipeActions {
                        Button(tr("Usuń", "Delete"), role: .destructive) { deleted = entry }
                    }
                    .contextMenu {
                        ShareLink(item: entry.url)
                        Button(tr("Zmień nazwę", "Rename"), systemImage: "pencil") {
                            name = entry.name
                            renamed = entry
                        }
                        Button(tr("Usuń", "Delete"), systemImage: "trash", role: .destructive) { deleted = entry }
                    }
                    .draggable(entry.url)
            }
            .dropDestination(for: RemoteDrag.self) { drags, _ in download(drags) }
        }
        .listStyle(.plain)
        .accessibilityIdentifier("DeviceFiles")
        .refreshable { reload() }
        .onAppear(perform: reload)
        .onChange(of: app.queue.activeCount) { reload() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in reload() }
        .quickLookPreview($previewed)
        .conflictDialog($plans, queue: app.queue)
        .nameDialog(tr("Zmień nazwę", "Rename"), isPresented: .present($renamed), name: $name, action: tr("Zmień nazwę", "Rename")) { [renamed] in
            guard let renamed else { return }
            attempt(tr("Nie zmieniono nazwy", "Not renamed")) { try FileManager.default.moveItem(at: renamed.url, to: folder.appending(path: name)) }
        }
        .alert(tr("Usunąć „\(deleted?.name ?? "")” z urządzenia?", "Delete “\(deleted?.name ?? "")” from this device?"), isPresented: .present($deleted), presenting: deleted) { entry in
            Button(tr("Usuń", "Delete"), role: .destructive) { attempt(tr("Nie usunięto", "Not deleted")) { try FileManager.default.removeItem(at: entry.url) } }
            Button(tr("Anuluj", "Cancel"), role: .cancel) {}
        }
        .problemAlert($problem)
    }

    @ViewBuilder private func row(_ entry: LocalEntry) -> some View {
        let detail = [entry.size?.fileSize, entry.modified?.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }.joined(separator: ", ")
        if entry.isDirectory {
            let label = FileRow(name: entry.name, symbol: "folder.fill", isFolder: true, detail: detail)
            if let openInPane {
                Button { openInPane(entry.url) } label: { label }.buttonStyle(.plain)
            } else {
                NavigationLink(value: entry.url) { label }
            }
        } else {
            Button { previewed = entry.url } label: { FileRow(name: entry.name, symbol: fileSymbol(entry.name), isFolder: false, detail: detail) }
                .buttonStyle(.plain)
        }
    }

    private func reload() {
        entries = (try? LocalEntry.list(folder)) ?? []
    }

    private func attempt(_ failure: String, _ work: () throws -> Void) {
        do { try work() } catch { problem = Problem(failure, error.localizedDescription) }
        reload()
    }

    private func download(_ drags: [RemoteDrag]) {
        Task {
            do {
                for drag in drags {
                    guard let profile = app.library.profile(drag.serverID) else { continue }
                    app.queue.addOrAsk(try await app.browser(for: profile).planDownload(drag.entries, to: folder), &plans)
                }
            } catch {
                problem = Problem(tr("Nie pobrano", "Not downloaded"), error)
            }
        }
    }
}

extension View {
    /// What an empty folder shows, as a row. A list takes drops only through its rows: one around it or
    /// over it never gets them. The height is fixed, because a row that asks for its list's height
    /// sends UIKit into an endless layout.
    func emptyFolderRow() -> some View {
        frame(maxWidth: .infinity, minHeight: 600)
            .contentShape(.rect)
            .buttonStyle(.borderless)
            .listRowSeparator(.hidden)
            .selectionDisabled()
    }
}
